package hxvlc.uwp;

#if winrt
import haxe.io.BytesData;

@:cppFileCode('
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <Windows.h>
#include <fileapifromapp.h>
#include <d3d11.h>
#include <d3d11_1.h>
#include <dxgi1_2.h>
#include <wrl/client.h>
#include <windows.graphics.directx.direct3d11.interop.h>
#include <roapi.h>
#include <atomic>
#include <memory>
#include <map>
#include <string>
#include <vector>
#include <thread>
#include <stdio.h>
#include <stdint.h>

#pragma comment(lib, "d3d11.lib")
#pragma comment(lib, "dxgi.lib")

extern "C" {
typedef void* (*PsychUwpVideoBrokerOpenHandleFn)(const wchar_t*, unsigned long, unsigned long, unsigned long);
extern PsychUwpVideoBrokerOpenHandleFn g_psych_uwp_broker_open_fn;
void* PsychUwpResolveStorageFileForPath(const wchar_t*);
}

namespace hxvlc_uwp_native {

static INIT_ONCE g_lockOnce = INIT_ONCE_STATIC_INIT;
static INIT_ONCE g_d3dOnce = INIT_ONCE_STATIC_INIT;
static Microsoft::WRL::ComPtr<ID3D11Device> g_d3dDevice;
static Microsoft::WRL::ComPtr<ID3D11DeviceContext> g_d3dContext;
static CRITICAL_SECTION g_d3dLock;
static CRITICAL_SECTION g_mapLock;
static CRITICAL_SECTION g_poolLock;
static int g_nextId = 1;
static volatile LONG g_replenishRunning = 0;

struct WarmPlayerItem {
	Windows::Media::Playback::MediaPlayer^ player = nullptr;
};
static std::vector<WarmPlayerItem> g_warmPool;

static BOOL CALLBACK InitLocksCallback(PINIT_ONCE, PVOID, PVOID*)
{
	InitializeCriticalSection(&g_d3dLock);
	InitializeCriticalSection(&g_mapLock);
	InitializeCriticalSection(&g_poolLock);
	return TRUE;
}

static void EnsureLocks()
{
	InitOnceExecuteOnce(&g_lockOnce, InitLocksCallback, nullptr, nullptr);
}

static BOOL CALLBACK InitD3DCallback(PINIT_ONCE, PVOID, PVOID*)
{
	EnsureLocks();
	UINT flags = D3D11_CREATE_DEVICE_BGRA_SUPPORT;
	D3D_FEATURE_LEVEL levels[] = {
		D3D_FEATURE_LEVEL_11_1,
		D3D_FEATURE_LEVEL_11_0,
		D3D_FEATURE_LEVEL_10_1,
		D3D_FEATURE_LEVEL_10_0
	};
	D3D_FEATURE_LEVEL flOut = D3D_FEATURE_LEVEL_11_0;
	HRESULT hr = D3D11CreateDevice(
		nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, flags,
		levels, ARRAYSIZE(levels), D3D11_SDK_VERSION,
		&g_d3dDevice, &flOut, &g_d3dContext
	);
	if (FAILED(hr)) {
		hr = D3D11CreateDevice(
			nullptr, D3D_DRIVER_TYPE_WARP, nullptr, flags,
			levels, ARRAYSIZE(levels), D3D11_SDK_VERSION,
			&g_d3dDevice, &flOut, &g_d3dContext
		);
	}
	if (SUCCEEDED(hr) && g_d3dDevice) {
		Microsoft::WRL::ComPtr<ID3D10Multithread> mt;
		if (SUCCEEDED(g_d3dDevice.As(&mt)) && mt) {
			mt->SetMultithreadProtected(TRUE);
		}
	}
	return TRUE;
}

static void EnsureD3D()
{
	InitOnceExecuteOnce(&g_d3dOnce, InitD3DCallback, nullptr, nullptr);
}

static void ReplenishWarmPoolAsync()
{
	EnsureLocks();
	if (InterlockedCompareExchange(&g_replenishRunning, 1, 0) != 0) {
		return;
	}
	std::thread([]() {
		EnsureD3D();
		for (;;) {
			EnterCriticalSection(&g_poolLock);
			size_t curSize = g_warmPool.size();
			LeaveCriticalSection(&g_poolLock);
			if (curSize >= 2) break;

			Windows::Media::Playback::MediaPlayer^ mp = nullptr;
			try {
				mp = ref new Windows::Media::Playback::MediaPlayer();
				mp->IsVideoFrameServerEnabled = true;
				mp->AutoPlay = false;
			} catch (...) {
				break;
			}
			if (mp != nullptr) {
				EnterCriticalSection(&g_poolLock);
				g_warmPool.push_back({ mp });
				LeaveCriticalSection(&g_poolLock);
			} else {
				break;
			}
		}
		InterlockedExchange(&g_replenishRunning, 0);
	}).detach();
}

static Windows::Media::Playback::MediaPlayer^ AcquireWarmOrNewPlayer()
{
	EnsureLocks();
	Windows::Media::Playback::MediaPlayer^ mp = nullptr;
	EnterCriticalSection(&g_poolLock);
	if (!g_warmPool.empty()) {
		mp = g_warmPool.back().player;
		g_warmPool.pop_back();
	}
	LeaveCriticalSection(&g_poolLock);

	ReplenishWarmPoolAsync();
	return mp;
}

static std::wstring Utf8ToWide(const char* s)
{
	if (!s || !*s) return std::wstring();
	int n = MultiByteToWideChar(CP_UTF8, 0, s, -1, nullptr, 0);
	if (n <= 1) return std::wstring();
	std::wstring w((size_t)(n - 1), (wchar_t)0);
	MultiByteToWideChar(CP_UTF8, 0, s, -1, &w[0], n);
	return w;
}

static Platform::String^ GuessMimeType(const std::wstring& path)
{
	size_t dot = path.find_last_of((wchar_t)46);
	if (dot != std::wstring::npos) {
		std::wstring ext = path.substr(dot);
		for (auto& ch : ext) {
			if (ch >= (wchar_t)65 && ch <= (wchar_t)90) ch = (wchar_t)(ch - 65 + 97);
		}
		if (ext == L".webm") return L"video/webm";
		if (ext == L".mov")  return L"video/quicktime";
		if (ext == L".mkv")  return L"video/x-matroska";
		if (ext == L".avi")  return L"video/x-msvideo";
		if (ext == L".wmv")  return L"video/x-ms-wmv";
	}
	return L"video/mp4";
}

template <typename T>
static T WaitAsyncWorker(Windows::Foundation::IAsyncOperation<T>^ op, DWORD timeoutMs = 15000)
{
	T res = T();
	if (op == nullptr) return res;
	HANDLE evt = CreateEventExW(nullptr, nullptr, CREATE_EVENT_MANUAL_RESET, EVENT_ALL_ACCESS);
	if (!evt) return res;
	op->Completed = ref new Windows::Foundation::AsyncOperationCompletedHandler<T>(
		[&res, evt](Windows::Foundation::IAsyncOperation<T>^ info, Windows::Foundation::AsyncStatus status) {
			if (status == Windows::Foundation::AsyncStatus::Completed) {
				try { res = info->GetResults(); } catch (...) {}
			}
			SetEvent(evt);
		});
	WaitForSingleObjectEx(evt, timeoutMs, FALSE);
	CloseHandle(evt);
	return res;
}

static void ClampVideoDims(uint32_t& w, uint32_t& h)
{
	if (w > 1280u || h > 720u) {
		double sx = 1280.0 / (double)w;
		double sy = 720.0 / (double)h;
		double sc = (sx < sy) ? sx : sy;
		w = ((uint32_t)((double)w * sc)) & ~1u;
		h = ((uint32_t)((double)h * sc)) & ~1u;
		if (w < 2u) w = 2u;
		if (h < 2u) h = 2u;
	}
}

struct PlayerSlot {
	CRITICAL_SECTION cs;
	CRITICAL_SECTION bufLock;
	Windows::Media::Playback::MediaPlayer^ player = nullptr;
	Windows::Graphics::DirectX::Direct3D11::IDirect3DSurface^ winrtSurface = nullptr;
	Microsoft::WRL::ComPtr<ID3D11Texture2D> gpuTex;
	Microsoft::WRL::ComPtr<ID3D11Texture2D> stageTex[2];
	int stageIdx = 0;
	bool stagePrimed = false;

	Windows::Foundation::EventRegistrationToken tokOpened{};
	Windows::Foundation::EventRegistrationToken tokFrame{};
	Windows::Foundation::EventRegistrationToken tokEnded{};
	Windows::Foundation::EventRegistrationToken tokFailed{};
	bool hasTokens = false;

	HANDLE frameEvent = nullptr;
	std::atomic<bool> frameSignaled{false};
	bool pumpStarted = false;

	std::vector<uint8_t> pixelBuf[2];
	std::vector<uint8_t> pumpBuf;
	bool bufSwapRB[2] = { false, false };
	std::atomic<bool> wantSwapRB{false};
	int frontBuf = 0;

	uint32_t videoW = 0;
	uint32_t videoH = 0;
	int64_t durationMs = 0;
	int64_t cachedPosMs = 0;
	uint32_t loadGeneration = 0;

	bool closing = false;
	bool isOpened = false;
	bool wantPlay = false;
	bool paused = false;
	bool loopEnabled = false;
	bool openedPending = false;
	bool endedPending = false;
	bool failedPending = false;
	bool hasNewFrame = false;
	double rate = 1.0;
	double volume = 1.0;

	PlayerSlot() {
		InitializeCriticalSection(&cs);
		InitializeCriticalSection(&bufLock);
		frameEvent = CreateEventExW(nullptr, nullptr, 0, EVENT_ALL_ACCESS);
	}
	~PlayerSlot() {
		if (frameEvent != nullptr) {
			CloseHandle(frameEvent);
			frameEvent = nullptr;
		}
		DeleteCriticalSection(&bufLock);
		DeleteCriticalSection(&cs);
	}

	bool EnsureSurfacesLocked(uint32_t w, uint32_t h) {
		if (w == 0 || h == 0) return false;
		if (winrtSurface != nullptr && gpuTex && stageTex[0] && stageTex[1] && videoW == w && videoH == h) {
			return true;
		}
		EnsureD3D();
		if (!g_d3dDevice || !g_d3dContext) return false;

		winrtSurface = nullptr;
		gpuTex.Reset();
		stageTex[0].Reset();
		stageTex[1].Reset();
		stageIdx = 0;
		stagePrimed = false;

		D3D11_TEXTURE2D_DESC desc = {};
		desc.Width = w;
		desc.Height = h;
		desc.MipLevels = 1;
		desc.ArraySize = 1;
		desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
		desc.SampleDesc.Count = 1;
		desc.Usage = D3D11_USAGE_DEFAULT;
		desc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;

		EnterCriticalSection(&g_d3dLock);
		HRESULT hr1 = g_d3dDevice->CreateTexture2D(&desc, nullptr, &gpuTex);
		D3D11_TEXTURE2D_DESC stDesc = desc;
		stDesc.Usage = D3D11_USAGE_STAGING;
		stDesc.BindFlags = 0;
		stDesc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
		HRESULT hr2 = SUCCEEDED(hr1) ? g_d3dDevice->CreateTexture2D(&stDesc, nullptr, &stageTex[0]) : hr1;
		HRESULT hr3 = SUCCEEDED(hr2) ? g_d3dDevice->CreateTexture2D(&stDesc, nullptr, &stageTex[1]) : hr2;
		LeaveCriticalSection(&g_d3dLock);

		if (FAILED(hr1) || FAILED(hr2) || FAILED(hr3) || !gpuTex || !stageTex[0] || !stageTex[1])
			return false;

		Microsoft::WRL::ComPtr<IDXGISurface> dxgiSurf;
		if (FAILED(gpuTex.As(&dxgiSurf)) || !dxgiSurf)
			return false;

		winrtSurface = Windows::Graphics::DirectX::Direct3D11::CreateDirect3DSurface(dxgiSurf.Get());
		if (winrtSurface == nullptr)
			return false;

		videoW = w;
		videoH = h;
		size_t byteCount = (size_t)w * (size_t)h * 4u;
		EnterCriticalSection(&bufLock);
		pixelBuf[0].assign(byteCount, 0);
		pixelBuf[1].assign(byteCount, 0);
		frontBuf = 0;
		bufSwapRB[0] = false;
		bufSwapRB[1] = false;
		hasNewFrame = false;
		LeaveCriticalSection(&bufLock);
		return true;
	}

	void CaptureFrameSafe() {
		Windows::Media::Playback::MediaPlayer^ mp = nullptr;
		Windows::Graphics::DirectX::Direct3D11::IDirect3DSurface^ surf = nullptr;
		Microsoft::WRL::ComPtr<ID3D11Texture2D> gpu;
		Microsoft::WRL::ComPtr<ID3D11Texture2D> stCur;
		Microsoft::WRL::ComPtr<ID3D11Texture2D> stPrev;
		bool primed = false;
		uint32_t capW = 0;
		uint32_t capH = 0;

		EnterCriticalSection(&cs);
		if (closing || player == nullptr) {
			LeaveCriticalSection(&cs);
			return;
		}
		mp = player;
		try {
			auto sess = mp->PlaybackSession;
			if (sess != nullptr) {
				cachedPosMs = sess->Position.Duration / 10000LL;
				uint32_t w = sess->NaturalVideoWidth;
				uint32_t h = sess->NaturalVideoHeight;
				if (w > 0 && h > 0) {
					ClampVideoDims(w, h);
					if (w != videoW || h != videoH || winrtSurface == nullptr || !gpuTex || !stageTex[0] || !stageTex[1]) {
						bool sizeChanged = (videoW != 0 && (w != videoW || h != videoH));
						EnsureSurfacesLocked(w, h);
						if (sizeChanged) {
							openedPending = true;
						}
					}
				}
			}
		} catch (...) {}

		surf = winrtSurface;
		gpu = gpuTex;
		int cur = stageIdx;
		int prev = 1 - cur;
		stCur = stageTex[cur];
		stPrev = stageTex[prev];
		primed = stagePrimed;
		stageIdx = prev;
		stagePrimed = true;
		capW = videoW;
		capH = videoH;
		LeaveCriticalSection(&cs);

		if (surf == nullptr || !gpu || !stCur || !stPrev || capW == 0 || capH == 0) {
			return;
		}

		size_t needed = (size_t)capW * (size_t)capH * 4u;
		if (pumpBuf.size() != needed) {
			pumpBuf.resize(needed);
		}

		bool swapNow = wantSwapRB.load();
		bool capturedOk = false;

		EnterCriticalSection(&g_d3dLock);
		if (g_d3dContext) {
			try {
				mp->CopyFrameToVideoSurface(surf);
				g_d3dContext->CopyResource(stCur.Get(), gpu.Get());
				ID3D11Texture2D* mapTarget = primed ? stPrev.Get() : stCur.Get();
				D3D11_MAPPED_SUBRESOURCE mapped = {};
				if (SUCCEEDED(g_d3dContext->Map(mapTarget, 0, D3D11_MAP_READ, 0, &mapped))) {
					const uint32_t rowBytes = capW * 4u;
					uint8_t* dst = pumpBuf.data();
					const uint8_t* src = (const uint8_t*)mapped.pData;
					if (swapNow) {
						for (uint32_t y = 0; y < capH; ++y) {
							const uint32_t* s32 = (const uint32_t*)(src + (size_t)y * mapped.RowPitch);
							uint32_t* d32 = (uint32_t*)(dst + (size_t)y * rowBytes);
							for (uint32_t x = 0; x < capW; ++x) {
								uint32_t px = s32[x];
								d32[x] = (px & 0xFF00FF00u) | ((px & 0x00FF0000u) >> 16) | ((px & 0x000000FFu) << 16);
							}
						}
					} else if (mapped.RowPitch == rowBytes) {
						memcpy(dst, src, needed);
					} else {
						for (uint32_t y = 0; y < capH; ++y) {
							memcpy(dst + (size_t)y * rowBytes, src + (size_t)y * mapped.RowPitch, rowBytes);
						}
					}
					g_d3dContext->Unmap(mapTarget, 0);
					capturedOk = true;
				}
			} catch (...) {}
		}
		LeaveCriticalSection(&g_d3dLock);

		if (capturedOk) {
			EnterCriticalSection(&bufLock);
			int back = 1 - frontBuf;
			if (!closing && pixelBuf[back].size() == needed) {
				pixelBuf[back].swap(pumpBuf);
				bufSwapRB[back] = swapNow;
				frontBuf = back;
				hasNewFrame = true;
			}
			LeaveCriticalSection(&bufLock);
		}
	}

	void StartPumpLocked(const std::shared_ptr<PlayerSlot>& selfShared) {
		if (pumpStarted || closing) return;
		pumpStarted = true;
		std::thread([self = selfShared]() mutable {
			RoInitialize(RO_INIT_MULTITHREADED);
			ULONGLONG lastCapTick = 0;
			for (;;) {
				HANDLE evt = self->frameEvent;
				if (evt != nullptr) {
					WaitForSingleObjectEx(evt, 50, FALSE);
				} else {
					Sleep(16);
				}

				bool shouldExit = false;
				bool shouldCapture = false;
				EnterCriticalSection(&self->cs);
				shouldExit = self->closing;
				if (!shouldExit && self->player != nullptr && self->isOpened) {
					if (self->frameSignaled.exchange(false)) {
						shouldCapture = true;
					} else if (self->wantPlay && !self->paused) {
						ULONGLONG nowTick = GetTickCount64();
						if (nowTick - lastCapTick >= 60ULL) {
							try {
								auto sess = self->player->PlaybackSession;
								if (sess != nullptr && sess->PlaybackState == Windows::Media::Playback::MediaPlaybackState::Playing) {
									shouldCapture = true;
								}
							} catch (...) {}
						}
					}
				}
				LeaveCriticalSection(&self->cs);

				if (shouldExit) break;
				if (!shouldCapture) continue;

				lastCapTick = GetTickCount64();
				self->CaptureFrameSafe();
			}
		}).detach();
	}

	void AttachCallbacksLocked(const std::shared_ptr<PlayerSlot>& selfShared) {
		if (player == nullptr || hasTokens) return;
		StartPumpLocked(selfShared);
		auto mp = player;
		std::weak_ptr<PlayerSlot> weakSlot = selfShared;

		tokOpened = mp->MediaOpened += ref new Windows::Foundation::TypedEventHandler<
			Windows::Media::Playback::MediaPlayer^, Platform::Object^>(
			[weakSlot](Windows::Media::Playback::MediaPlayer^ sender, Platform::Object^) {
				auto self = weakSlot.lock();
				if (!self) return;
				EnterCriticalSection(&self->cs);
				if (!self->closing && sender != nullptr) {
					try {
						auto sess = sender->PlaybackSession;
						uint32_t w = sess->NaturalVideoWidth;
						uint32_t h = sess->NaturalVideoHeight;
						if (w == 0 || h == 0) { w = 1280; h = 720; }
						ClampVideoDims(w, h);
						self->EnsureSurfacesLocked(w, h);
						self->durationMs = sess->NaturalDuration.Duration / 10000LL;
						self->cachedPosMs = 0;
						sess->PlaybackRate = self->rate;
						sender->Volume = self->volume;
						sender->IsLoopingEnabled = self->loopEnabled;
						self->isOpened = true;
						self->openedPending = true;
						if (self->wantPlay && !self->paused) {
							sender->Play();
						} else {
							sender->Pause();
						}
					} catch (...) {}
				}
				LeaveCriticalSection(&self->cs);
			});

		tokFrame = mp->VideoFrameAvailable += ref new Windows::Foundation::TypedEventHandler<
			Windows::Media::Playback::MediaPlayer^, Platform::Object^>(
			[weakSlot](Windows::Media::Playback::MediaPlayer^, Platform::Object^) {
				auto self = weakSlot.lock();
				if (!self || self->closing) return;
				self->frameSignaled.store(true);
				if (self->frameEvent != nullptr) {
					SetEvent(self->frameEvent);
				}
			});

		tokEnded = mp->MediaEnded += ref new Windows::Foundation::TypedEventHandler<
			Windows::Media::Playback::MediaPlayer^, Platform::Object^>(
			[weakSlot](Windows::Media::Playback::MediaPlayer^, Platform::Object^) {
				auto self = weakSlot.lock();
				if (!self) return;
				EnterCriticalSection(&self->cs);
				if (!self->closing) {
					self->wantPlay = false;
					self->endedPending = true;
				}
				LeaveCriticalSection(&self->cs);
			});

		tokFailed = mp->MediaFailed += ref new Windows::Foundation::TypedEventHandler<
			Windows::Media::Playback::MediaPlayer^, Windows::Media::Playback::MediaPlayerFailedEventArgs^>(
			[weakSlot](Windows::Media::Playback::MediaPlayer^, Windows::Media::Playback::MediaPlayerFailedEventArgs^) {
				auto self = weakSlot.lock();
				if (!self) return;
				EnterCriticalSection(&self->cs);
				if (!self->closing) {
					self->wantPlay = false;
					self->failedPending = true;
				}
				LeaveCriticalSection(&self->cs);
			});

		hasTokens = true;
	}
};

static std::map<int, std::shared_ptr<PlayerSlot>> g_players;

static std::shared_ptr<PlayerSlot> FindSlot(int id)
{
	EnsureLocks();
	std::shared_ptr<PlayerSlot> res;
	EnterCriticalSection(&g_mapLock);
	auto it = g_players.find(id);
	if (it != g_players.end()) res = it->second;
	LeaveCriticalSection(&g_mapLock);
	return res;
}

static int CreateSlot()
{
	EnsureLocks();
	auto slot = std::make_shared<PlayerSlot>();

	// Pop a pre-warmed MediaPlayer in ~0.01ms if ready; otherwise create asynchronously on worker thread!
	auto warmMp = AcquireWarmOrNewPlayer();
	if (warmMp != nullptr) {
		EnterCriticalSection(&slot->cs);
		slot->player = warmMp;
		slot->AttachCallbacksLocked(slot);
		LeaveCriticalSection(&slot->cs);
	}

	EnterCriticalSection(&g_mapLock);
	int id = g_nextId++;
	g_players[id] = slot;
	LeaveCriticalSection(&g_mapLock);
	return id;
}

static void DestroySlot(int id)
{
	EnsureLocks();
	std::shared_ptr<PlayerSlot> slot;
	EnterCriticalSection(&g_mapLock);
	auto it = g_players.find(id);
	if (it != g_players.end()) {
		slot = it->second;
		g_players.erase(it);
	}
	LeaveCriticalSection(&g_mapLock);
	if (!slot) return;

	Windows::Media::Playback::MediaPlayer^ mp = nullptr;
	bool hadTokens = false;
	auto tOpen = slot->tokOpened;
	auto tFrame = slot->tokFrame;
	auto tEnd = slot->tokEnded;
	auto tFail = slot->tokFailed;

	EnterCriticalSection(&slot->cs);
	slot->closing = true;
	slot->wantPlay = false;
	mp = slot->player;
	slot->player = nullptr;
	hadTokens = slot->hasTokens;
	slot->hasTokens = false;
	slot->winrtSurface = nullptr;
	slot->gpuTex.Reset();
	slot->stageTex[0].Reset();
	slot->stageTex[1].Reset();
	LeaveCriticalSection(&slot->cs);

	EnterCriticalSection(&slot->bufLock);
	slot->hasNewFrame = false;
	slot->pixelBuf[0].clear();
	slot->pixelBuf[1].clear();
	LeaveCriticalSection(&slot->bufLock);

	if (slot->frameEvent != nullptr) {
		SetEvent(slot->frameEvent);
	}

	if (mp != nullptr) {
		// Dispose MediaPlayer asynchronously on worker thread so main thread never stalls on teardown either!
		std::thread([mp, hadTokens, tOpen, tFrame, tEnd, tFail]() mutable {
			try {
				if (hadTokens) {
					mp->MediaOpened -= tOpen;
					mp->VideoFrameAvailable -= tFrame;
					mp->MediaEnded -= tEnd;
					mp->MediaFailed -= tFail;
				}
				mp->Pause();
				mp->Source = nullptr;
				delete mp;
			} catch (...) {}
		}).detach();
	}
}

static bool EnsureSlotPlayerOnWorker(const std::shared_ptr<PlayerSlot>& self)
{
	EnterCriticalSection(&self->cs);
	if (self->closing) {
		LeaveCriticalSection(&self->cs);
		return false;
	}
	bool alreadyHas = (self->player != nullptr);
	LeaveCriticalSection(&self->cs);
	if (alreadyHas) return true;

	EnsureD3D();
	Windows::Media::Playback::MediaPlayer^ mp = nullptr;
	try {
		mp = ref new Windows::Media::Playback::MediaPlayer();
		mp->IsVideoFrameServerEnabled = true;
		mp->AutoPlay = false;
	} catch (...) {
		return false;
	}

	EnterCriticalSection(&self->cs);
	if (self->closing) {
		LeaveCriticalSection(&self->cs);
		try { delete mp; } catch (...) {}
		return false;
	}
	if (self->player == nullptr) {
		self->player = mp;
		self->AttachCallbacksLocked(self);
	} else {
		try { delete mp; } catch (...) {}
	}
	LeaveCriticalSection(&self->cs);
	return true;
}

static bool LoadPath(int id, const char* utf8Path, bool loop)
{
	auto slot = FindSlot(id);
	if (!slot || !utf8Path || !*utf8Path) return false;

	std::wstring wpath = Utf8ToWide(utf8Path);
	if (wpath.empty()) return false;

	uint32_t gen = 0;
	EnterCriticalSection(&slot->cs);
	if (slot->closing) {
		LeaveCriticalSection(&slot->cs);
		return false;
	}
	gen = ++slot->loadGeneration;
	slot->isOpened = false;
	slot->loopEnabled = loop;
	slot->openedPending = false;
	slot->endedPending = false;
	slot->failedPending = false;
	slot->durationMs = 0;
	slot->cachedPosMs = 0;
	LeaveCriticalSection(&slot->cs);

	EnterCriticalSection(&slot->bufLock);
	slot->hasNewFrame = false;
	LeaveCriticalSection(&slot->bufLock);

	// Perform ALL MediaPlayer/MediaSource initialization on an MTA worker thread
	// so main render thread completes LoadPath in < 0.02 ms with ZERO hitch!
	std::weak_ptr<PlayerSlot> weakSlot = slot;
	std::thread([weakSlot, wpath, loop, gen]() {
		auto self = weakSlot.lock();
		if (!self) return;
		EnsureD3D();
		if (!EnsureSlotPlayerOnWorker(self)) {
			EnterCriticalSection(&self->cs);
			if (!self->closing && self->loadGeneration == gen) self->failedPending = true;
			LeaveCriticalSection(&self->cs);
			return;
		}

		Windows::Media::Core::MediaSource^ mediaSrc = nullptr;

		if (wpath.find(L"://") != std::wstring::npos) {
			try {
				auto uri = ref new Windows::Foundation::Uri(ref new Platform::String(wpath.c_str()));
				mediaSrc = Windows::Media::Core::MediaSource::CreateFromUri(uri);
			} catch (...) {}
		} else if (!(wpath.size() >= 2 && wpath[1] == (wchar_t)58)) {
			// Packaged .appx asset -> ms-appx:///...
			std::wstring rel = wpath;
			for (auto& c : rel) { if (c == (wchar_t)92) c = (wchar_t)47; }
			while (rel.rfind(L"./", 0) == 0) rel.erase(0, 2);
			while (!rel.empty() && rel[0] == (wchar_t)47) rel.erase(0, 1);
			std::wstring uriStr = L"ms-appx:///" + rel;
			try {
				auto uri = ref new Windows::Foundation::Uri(ref new Platform::String(uriStr.c_str()));
				mediaSrc = Windows::Media::Core::MediaSource::CreateFromUri(uri);
			} catch (...) {}
		} else {
			// External / USB / cached SSD mod video path
			std::wstring winPath = wpath;
			for (auto& c : winPath) { if (c == (wchar_t)47) c = (wchar_t)92; }

			// 1) Zero-RAM-copy USB StorageFile stream via cached StorageUtil resolver
			void* rawSf = PsychUwpResolveStorageFileForPath(winPath.c_str());
			if (rawSf != nullptr) {
				Microsoft::WRL::ComPtr<IUnknown> sfKeepAlive;
				sfKeepAlive.Attach(reinterpret_cast<IUnknown*>(rawSf));
				try {
					Platform::Object^ obj = reinterpret_cast<Platform::Object^>(rawSf);
					auto sf = dynamic_cast<Windows::Storage::StorageFile^>(obj);
					if (sf != nullptr) {
						mediaSrc = Windows::Media::Core::MediaSource::CreateFromStorageFile(sf);
					}
				} catch (...) {}
			}

			// 2) StorageFile::GetFileFromPathAsync (for accessible local/SD paths)
			if (mediaSrc == nullptr) {
				try {
					auto sf = WaitAsyncWorker(Windows::Storage::StorageFile::GetFileFromPathAsync(ref new Platform::String(winPath.c_str())));
					if (sf != nullptr) {
						mediaSrc = Windows::Media::Core::MediaSource::CreateFromStorageFile(sf);
					}
				} catch (...) {}
			}

			if (mediaSrc == nullptr) {
				std::vector<uint8_t> buf;
				FILE* fp = _wfopen(winPath.c_str(), L"rb");
				if (fp) {
					_fseeki64(fp, 0, SEEK_END);
					int64_t sz = _ftelli64(fp);
					_fseeki64(fp, 0, SEEK_SET);
					if (sz > 0 && sz <= 512LL * 1024LL * 1024LL) {
						buf.resize((size_t)sz);
						size_t rd = fread(buf.data(), 1, (size_t)sz, fp);
						buf.resize(rd);
					}
					fclose(fp);
					fp = nullptr;
				} else {
					CREATEFILE2_EXTENDED_PARAMETERS ext = {};
					ext.dwSize = sizeof(ext);
					ext.dwFileAttributes = FILE_ATTRIBUTE_NORMAL;
					ext.dwFileFlags = FILE_FLAG_SEQUENTIAL_SCAN;
					static const DWORD shareAttempts[3] = {
						FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
						FILE_SHARE_READ | FILE_SHARE_WRITE,
						FILE_SHARE_READ
					};
					HANDLE hFile = CreateFile2FromAppW(winPath.c_str(), GENERIC_READ, shareAttempts[0], OPEN_EXISTING, &ext);
					DWORD lastErr = (hFile == INVALID_HANDLE_VALUE) ? GetLastError() : ERROR_SUCCESS;
					for (int si = 1; si < 3 && hFile == INVALID_HANDLE_VALUE && (lastErr == ERROR_SHARING_VIOLATION || lastErr == ERROR_ACCESS_DENIED); ++si) {
						hFile = CreateFile2FromAppW(winPath.c_str(), GENERIC_READ, shareAttempts[si], OPEN_EXISTING, &ext);
						lastErr = (hFile == INVALID_HANDLE_VALUE) ? GetLastError() : ERROR_SUCCESS;
					}
					if (hFile == INVALID_HANDLE_VALUE && lastErr == ERROR_ACCESS_DENIED && g_psych_uwp_broker_open_fn != nullptr) {
						hFile = (HANDLE)g_psych_uwp_broker_open_fn(winPath.c_str(), (unsigned long)GENERIC_READ, (unsigned long)FILE_SHARE_READ, (unsigned long)OPEN_EXISTING);
					}
					if (hFile != INVALID_HANDLE_VALUE) {
						LARGE_INTEGER li = {};
						if (GetFileSizeEx(hFile, &li) && li.QuadPart > 0 && li.QuadPart <= 512LL * 1024LL * 1024LL) {
							buf.resize((size_t)li.QuadPart);
							size_t totalRead = 0;
							while (totalRead < buf.size()) {
								DWORD chunk = (buf.size() - totalRead > 1048576U) ? 1048576U : (DWORD)(buf.size() - totalRead);
								DWORD got = 0;
								if (!ReadFile(hFile, buf.data() + totalRead, chunk, &got, nullptr) || got == 0) break;
								totalRead += (size_t)got;
							}
							buf.resize(totalRead);
						}
						CloseHandle(hFile);
					}
				}

				if (!buf.empty()) {
					try {
						auto memStream = ref new Windows::Storage::Streams::InMemoryRandomAccessStream();
						auto writer = ref new Windows::Storage::Streams::DataWriter(memStream);
						writer->WriteBytes(Platform::ArrayReference<uint8_t>(buf.data(), (unsigned int)buf.size()));
						WaitAsyncWorker(writer->StoreAsync());
						writer->DetachStream();
						memStream->Seek(0);
						mediaSrc = Windows::Media::Core::MediaSource::CreateFromStream(memStream, GuessMimeType(winPath));
					} catch (...) {}
				}
			}
		}

		EnterCriticalSection(&self->cs);
		if (!self->closing && self->player != nullptr && self->loadGeneration == gen) {
			if (mediaSrc != nullptr) {
				try {
					self->player->IsLoopingEnabled = loop;
					self->player->Volume = self->volume;
					self->player->Source = mediaSrc;
					if (self->wantPlay && !self->paused) {
						self->player->Play();
					}
				} catch (...) {
					self->failedPending = true;
				}
			} else {
				self->failedPending = true;
			}
		}
		LeaveCriticalSection(&self->cs);
	}).detach();

	return true;
}

static bool LoadBytes(int id, const uint8_t* ptr, int len, bool loop)
{
	auto slot = FindSlot(id);
	if (!slot || !ptr || len <= 0) return false;

	std::vector<uint8_t> copyBuf(ptr, ptr + len);
	uint32_t gen = 0;
	EnterCriticalSection(&slot->cs);
	if (slot->closing) {
		LeaveCriticalSection(&slot->cs);
		return false;
	}
	gen = ++slot->loadGeneration;
	slot->isOpened = false;
	slot->loopEnabled = loop;
	slot->openedPending = false;
	slot->endedPending = false;
	slot->failedPending = false;
	slot->durationMs = 0;
	slot->cachedPosMs = 0;
	LeaveCriticalSection(&slot->cs);

	EnterCriticalSection(&slot->bufLock);
	slot->hasNewFrame = false;
	LeaveCriticalSection(&slot->bufLock);

	std::weak_ptr<PlayerSlot> weakSlot = slot;
	std::thread([weakSlot, copyBuf = std::move(copyBuf), loop, gen]() {
		auto self = weakSlot.lock();
		if (!self) return;
		EnsureD3D();
		if (!EnsureSlotPlayerOnWorker(self)) {
			EnterCriticalSection(&self->cs);
			if (!self->closing && self->loadGeneration == gen) self->failedPending = true;
			LeaveCriticalSection(&self->cs);
			return;
		}
		Windows::Media::Core::MediaSource^ mediaSrc = nullptr;
		try {
			auto memStream = ref new Windows::Storage::Streams::InMemoryRandomAccessStream();
			auto writer = ref new Windows::Storage::Streams::DataWriter(memStream);
			writer->WriteBytes(Platform::ArrayReference<uint8_t>(const_cast<uint8_t*>(copyBuf.data()), (unsigned int)copyBuf.size()));
			WaitAsyncWorker(writer->StoreAsync());
			writer->DetachStream();
			memStream->Seek(0);
			mediaSrc = Windows::Media::Core::MediaSource::CreateFromStream(memStream, L"video/mp4");
		} catch (...) {}

		EnterCriticalSection(&self->cs);
		if (!self->closing && self->player != nullptr && self->loadGeneration == gen) {
			if (mediaSrc != nullptr) {
				try {
					self->player->IsLoopingEnabled = loop;
					self->player->Volume = self->volume;
					self->player->Source = mediaSrc;
					if (self->wantPlay && !self->paused) self->player->Play();
				} catch (...) { self->failedPending = true; }
			} else {
				self->failedPending = true;
			}
		}
		LeaveCriticalSection(&self->cs);
	}).detach();

	return true;
}

} // namespace hxvlc_uwp_native
')
class UWPVideoBackend
{
	public static function warmupAsync():Void
	{
		untyped __cpp__('hxvlc_uwp_native::ReplenishWarmPoolAsync()');
	}

	public static function create():Int
	{
		return untyped __cpp__('hxvlc_uwp_native::CreateSlot()');
	}

	public static function destroy(id:Int):Void
	{
		untyped __cpp__('hxvlc_uwp_native::DestroySlot({0})', id);
	}

	public static function loadFromPath(id:Int, path:String, loop:Bool):Bool
	{
		if (path == null || path.length == 0)
			return false;
		return untyped __cpp__('hxvlc_uwp_native::LoadPath({0}, {1}.utf8_str(), {2})', id, path, loop);
	}

	public static function loadFromBytes(id:Int, data:BytesData, loop:Bool):Bool
	{
		if (data == null || data.length == 0)
			return false;
		final len:Int = data.length;
		return untyped __cpp__('hxvlc_uwp_native::LoadBytes({0}, (const uint8_t*)({1}->GetBase()), {2}, {3})', id, data, len, loop);
	}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return false;
		EnterCriticalSection(&slot->cs);
		slot->wantPlay = true;
		slot->paused = false;
		auto mp = (!slot->closing && slot->isOpened) ? slot->player : nullptr;
		LeaveCriticalSection(&slot->cs);
		if (mp != nullptr) {
			std::thread([mp]() {
				try { mp->Play(); } catch (...) {}
			}).detach();
		}
		return true;
	')
	public static function play(id:Int):Bool
	{
		return false;
	}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return;
		EnterCriticalSection(&slot->cs);
		slot->paused = true;
		auto mp = (!slot->closing && slot->isOpened) ? slot->player : nullptr;
		LeaveCriticalSection(&slot->cs);
		if (mp != nullptr) {
			std::thread([mp]() {
				try { mp->Pause(); } catch (...) {}
			}).detach();
		}
	')
	public static function pause(id:Int):Void {}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return;
		EnterCriticalSection(&slot->cs);
		Windows::Media::Playback::MediaPlayer^ mp = nullptr;
		if (slot->wantPlay) {
			slot->paused = false;
			if (!slot->closing && slot->isOpened) mp = slot->player;
		}
		LeaveCriticalSection(&slot->cs);
		if (mp != nullptr) {
			std::thread([mp]() {
				try { mp->Play(); } catch (...) {}
			}).detach();
		}
	')
	public static function resume(id:Int):Void {}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return;
		EnterCriticalSection(&slot->cs);
		slot->wantPlay = false;
		slot->paused = false;
		slot->cachedPosMs = 0;
		auto mp = (!slot->closing && slot->isOpened) ? slot->player : nullptr;
		LeaveCriticalSection(&slot->cs);
		if (mp != nullptr) {
			std::thread([mp]() {
				try {
					mp->Pause();
					Windows::Foundation::TimeSpan ts;
					ts.Duration = 0;
					mp->PlaybackSession->Position = ts;
				} catch (...) {}
			}).detach();
		}
	')
	public static function stop(id:Int):Void {}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return false;
		bool res = false;
		EnterCriticalSection(&slot->cs);
		res = slot->wantPlay && !slot->paused && !slot->closing;
		LeaveCriticalSection(&slot->cs);
		return res;
	')
	public static function isPlaying(id:Int):Bool
	{
		return false;
	}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return 0;
		EnterCriticalSection(&slot->cs);
		int w = (int)slot->videoW;
		LeaveCriticalSection(&slot->cs);
		return w;
	')
	public static function getWidth(id:Int):Int
	{
		return 0;
	}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return 0;
		EnterCriticalSection(&slot->cs);
		int h = (int)slot->videoH;
		LeaveCriticalSection(&slot->cs);
		return h;
	')
	public static function getHeight(id:Int):Int
	{
		return 0;
	}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return false;
		bool res = false;
		EnterCriticalSection(&slot->cs);
		if (slot->openedPending) {
			slot->openedPending = false;
			res = true;
		}
		LeaveCriticalSection(&slot->cs);
		return res;
	')
	public static function pollOpened(id:Int):Bool
	{
		return false;
	}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return false;
		bool res = false;
		EnterCriticalSection(&slot->cs);
		if (slot->endedPending) {
			slot->endedPending = false;
			res = true;
		}
		LeaveCriticalSection(&slot->cs);
		return res;
	')
	public static function pollEnded(id:Int):Bool
	{
		return false;
	}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return false;
		bool res = false;
		EnterCriticalSection(&slot->cs);
		if (slot->failedPending) {
			slot->failedPending = false;
			res = true;
		}
		LeaveCriticalSection(&slot->cs);
		return res;
	')
	public static function pollFailed(id:Int):Bool
	{
		return false;
	}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot || outBytes == null()) return false;
		slot->wantSwapRB.store(swapRB);
		bool copied = false;
		EnterCriticalSection(&slot->bufLock);
		const int idx = slot->frontBuf;
		if (!slot->closing && slot->hasNewFrame && !slot->pixelBuf[idx].empty()) {
			size_t needed = slot->pixelBuf[idx].size();
			if ((size_t)outBytes->length >= needed) {
				uint8_t* dst = (uint8_t*)(outBytes->GetBase());
				const uint8_t* src = slot->pixelBuf[idx].data();
				if (slot->bufSwapRB[idx] != swapRB) {
					const uint32_t* src32 = (const uint32_t*)src;
					uint32_t* dst32 = (uint32_t*)dst;
					size_t count = needed >> 2;
					for (size_t i = 0; i < count; ++i) {
						uint32_t px = src32[i];
						dst32[i] = (px & 0xFF00FF00u) | ((px & 0x00FF0000u) >> 16) | ((px & 0x000000FFu) << 16);
					}
				} else {
					memcpy(dst, src, needed);
				}
				slot->hasNewFrame = false;
				copied = true;
			}
		}
		LeaveCriticalSection(&slot->bufLock);
		return copied;
	')
	public static function copyFrame(id:Int, outBytes:BytesData, swapRB:Bool):Bool
	{
		return false;
	}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return 0;
		EnterCriticalSection(&slot->cs);
		int ms = (int)slot->cachedPosMs;
		LeaveCriticalSection(&slot->cs);
		return ms;
	')
	public static function getTimeMs(id:Int):Int
	{
		return 0;
	}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return;
		if (ms < 0) ms = 0;
		EnterCriticalSection(&slot->cs);
		slot->cachedPosMs = ms;
		auto mp = (!slot->closing && slot->isOpened) ? slot->player : nullptr;
		LeaveCriticalSection(&slot->cs);
		if (mp != nullptr) {
			long long targetTicks = (long long)ms * 10000LL;
			std::thread([mp, targetTicks]() {
				try {
					Windows::Foundation::TimeSpan ts;
					ts.Duration = targetTicks;
					mp->PlaybackSession->Position = ts;
				} catch (...) {}
			}).detach();
		}
	')
	public static function setTimeMs(id:Int, ms:Int):Void {}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return 0;
		EnterCriticalSection(&slot->cs);
		int len = (int)slot->durationMs;
		LeaveCriticalSection(&slot->cs);
		return len;
	')
	public static function getLengthMs(id:Int):Int
	{
		return 0;
	}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return 1.0;
		EnterCriticalSection(&slot->cs);
		double r = slot->rate;
		LeaveCriticalSection(&slot->cs);
		return r;
	')
	public static function getRate(id:Int):Float
	{
		return 1.0;
	}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return;
		if (rate < 0.05) rate = 0.05;
		if (rate > 8.0) rate = 8.0;
		EnterCriticalSection(&slot->cs);
		slot->rate = rate;
		auto mp = (!slot->closing && slot->isOpened) ? slot->player : nullptr;
		LeaveCriticalSection(&slot->cs);
		if (mp != nullptr) {
			std::thread([mp, rate]() {
				try { mp->PlaybackSession->PlaybackRate = rate; } catch (...) {}
			}).detach();
		}
	')
	public static function setRate(id:Int, rate:Float):Void {}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return 1.0;
		EnterCriticalSection(&slot->cs);
		double v = slot->volume;
		LeaveCriticalSection(&slot->cs);
		return v;
	')
	public static function getVolume(id:Int):Float
	{
		return 1.0;
	}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return;
		if (vol < 0.0) vol = 0.0;
		if (vol > 1.0) vol = 1.0;
		EnterCriticalSection(&slot->cs);
		slot->volume = vol;
		auto mp = (!slot->closing) ? slot->player : nullptr;
		LeaveCriticalSection(&slot->cs);
		if (mp != nullptr) {
			std::thread([mp, vol]() {
				try { mp->Volume = vol; } catch (...) {}
			}).detach();
		}
	')
	public static function setVolume(id:Int, vol:Float):Void {}
}
#end
