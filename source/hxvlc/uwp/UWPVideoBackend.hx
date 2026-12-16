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
#include <deque>
#include <thread>
#include <cmath>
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
static std::atomic<int> g_activeVideoCount{0};
static bool g_isXboxConsole = false;
static uint8_t g_studioToFullLut[256];

struct WarmPlayerItem {
	Windows::Media::Playback::MediaPlayer^ player = nullptr;
};
static std::vector<WarmPlayerItem> g_warmPool;

static BOOL CALLBACK InitLocksCallback(PINIT_ONCE, PVOID, PVOID*)
{
	InitializeCriticalSection(&g_d3dLock);
	InitializeCriticalSection(&g_mapLock);
	InitializeCriticalSection(&g_poolLock);
	for (int i = 0; i < 256; ++i) {
		int v = ((i - 16) * 255 + 109) / 219;
		if (v < 0) v = 0;
		if (v > 255) v = 255;
		g_studioToFullLut[i] = (uint8_t)v;
	}
	try {
		auto vi = Windows::System::Profile::AnalyticsInfo::VersionInfo;
		if (vi != nullptr && vi->DeviceFamily != nullptr) {
			std::wstring fam = vi->DeviceFamily->Data();
			if (fam == L"Windows.Xbox") {
				g_isXboxConsole = true;
			}
		}
	} catch (...) {}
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
		nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, flags | D3D11_CREATE_DEVICE_VIDEO_SUPPORT,
		levels, ARRAYSIZE(levels), D3D11_SDK_VERSION,
		&g_d3dDevice, &flOut, &g_d3dContext
	);
	if (FAILED(hr)) {
		hr = D3D11CreateDevice(
			nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, flags,
			levels, ARRAYSIZE(levels), D3D11_SDK_VERSION,
			&g_d3dDevice, &flOut, &g_d3dContext
		);
	}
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
			if (curSize >= 4) break;

			Windows::Media::Playback::MediaPlayer^ mp = nullptr;
			try {
				mp = ref new Windows::Media::Playback::MediaPlayer();
				mp->IsVideoFrameServerEnabled = true;
				mp->AutoPlay = false;
				try { mp->CommandManager->IsEnabled = false; } catch (...) {}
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

static void ClampVideoDims(uint32_t& w, uint32_t& h, uint32_t maxW = 1280u, uint32_t maxH = 720u)
{
	if (maxW == 0u) maxW = 1280u;
	if (maxH == 0u) maxH = 720u;
	if (w > maxW || h > maxH) {
		double sx = (double)maxW / (double)w;
		double sy = (double)maxH / (double)h;
		double sc = (sx < sy) ? sx : sy;
		w = ((uint32_t)((double)w * sc)) & ~1u;
		h = ((uint32_t)((double)h * sc)) & ~1u;
		if (w < 2u) w = 2u;
		if (h < 2u) h = 2u;
	}
}

enum PlayerCmdType {
	CMD_PLAY = 1,
	CMD_PAUSE = 2,
	CMD_STOP = 3,
	CMD_SEEK = 4,
	CMD_RATE = 5,
	CMD_VOLUME = 6,
	CMD_PAUSE_AT_ZERO = 7
};

struct PlayerCmd {
	int type = 0;
	int64_t i64Val = 0;
	double dVal = 0.0;
};

struct PlayerSlot {
	CRITICAL_SECTION cs;
	CRITICAL_SECTION bufLock;
	CRITICAL_SECTION gpuCopyLock;
	Windows::Media::Playback::MediaPlayer^ player = nullptr;
	Windows::Media::Core::MediaSource^ mediaSource = nullptr;
	Windows::Graphics::DirectX::Direct3D11::IDirect3DSurface^ winrtSurface[2] = { nullptr, nullptr };
	Microsoft::WRL::ComPtr<ID3D11Texture2D> gpuTex[2];
	int gpuWriteIdx = 0;
	Microsoft::WRL::ComPtr<ID3D11Texture2D> stageTex[3];
	int stageReading = -1;
	int stageLatestWritten = -1;
	uint64_t stageWriteSeq = 0;
	uint64_t stageMappedSeq = 0;
	std::deque<PlayerCmd> cmdQueue;

	Windows::Foundation::EventRegistrationToken tokOpened{};
	Windows::Foundation::EventRegistrationToken tokFrame{};
	Windows::Foundation::EventRegistrationToken tokEnded{};
	Windows::Foundation::EventRegistrationToken tokFailed{};
	bool hasTokens = false;

	HANDLE frameEvent = nullptr;
	std::atomic<bool> hasNewFrameAtomic{false};
	std::atomic<bool> openedPendingAtomic{false};
	std::atomic<bool> endedPendingAtomic{false};
	std::atomic<bool> failedPendingAtomic{false};
	std::atomic<bool> isPlayingAtomic{false};
	std::atomic<uint32_t> videoWAtomic{0};
	std::atomic<uint32_t> videoHAtomic{0};
	std::atomic<int64_t> durationMsAtomic{0};
	std::atomic<int64_t> cachedPosMsAtomic{0};
	bool pumpStarted = false;

	std::vector<uint8_t> pixelBuf[2];
	std::vector<uint8_t> pumpBuf;
	std::vector<uint32_t> rowCache;
	bool bufSwapRB[2] = { false, false };
	std::atomic<bool> wantSwapRB{false};
	int frontBuf = 0;

	uint32_t videoW = 0;
	uint32_t videoH = 0;
	uint32_t maxClampW = 1280u;
	uint32_t maxClampH = 720u;
	int64_t durationMs = 0;
	int64_t cachedPosMs = 0;
	uint32_t loadGeneration = 0;

	bool closing = false;
	bool activeCounted = false;
	bool isOpened = false;
	bool wantPlay = false;
	bool paused = false;
	bool prewarmPending = false;
	ULONGLONG prewarmStartTick = 0;
	ULONGLONG playRequestTick = 0;
	bool hasPendingSeek = false;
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
		InitializeCriticalSection(&gpuCopyLock);
		frameEvent = CreateEventExW(nullptr, nullptr, 0, EVENT_ALL_ACCESS);
	}
	~PlayerSlot() {
		if (frameEvent != nullptr) {
			CloseHandle(frameEvent);
			frameEvent = nullptr;
		}
		DeleteCriticalSection(&gpuCopyLock);
		DeleteCriticalSection(&bufLock);
		DeleteCriticalSection(&cs);
	}

	void UpdateActiveCountLocked() {
		const bool playingNow = (!closing && wantPlay && !paused);
		isPlayingAtomic.store(playingNow, std::memory_order_relaxed);
		const bool shouldCount = (playingNow && isOpened);
		if (shouldCount && !activeCounted) {
			activeCounted = true;
			g_activeVideoCount.fetch_add(1, std::memory_order_relaxed);
		} else if (!shouldCount && activeCounted) {
			activeCounted = false;
			int prev = g_activeVideoCount.fetch_sub(1, std::memory_order_relaxed);
			if (prev <= 0) g_activeVideoCount.store(0, std::memory_order_relaxed);
		}
	}

	void EnqueueCmdLocked(int type, int64_t i64Val, double dVal) {
		if (closing) return;
		if (!cmdQueue.empty()) {
			if (type == CMD_VOLUME || type == CMD_RATE || type == CMD_SEEK) {
				for (auto it = cmdQueue.begin(); it != cmdQueue.end(); ) {
					if (it->type == type) it = cmdQueue.erase(it);
					else ++it;
				}
			} else if (type == CMD_PLAY || type == CMD_PAUSE || type == CMD_STOP || type == CMD_PAUSE_AT_ZERO) {
				for (auto it = cmdQueue.begin(); it != cmdQueue.end(); ) {
					if (it->type == CMD_PLAY || it->type == CMD_PAUSE || it->type == CMD_PAUSE_AT_ZERO) it = cmdQueue.erase(it);
					else ++it;
				}
				if (type == CMD_STOP || type == CMD_PAUSE_AT_ZERO) {
					for (auto it = cmdQueue.begin(); it != cmdQueue.end(); ) {
						if (it->type == CMD_SEEK || it->type == CMD_STOP || it->type == CMD_PAUSE_AT_ZERO) it = cmdQueue.erase(it);
						else ++it;
					}
				}
			}
		}
		cmdQueue.push_back({ type, i64Val, dVal });
		if (frameEvent != nullptr) {
			SetEvent(frameEvent);
		}
	}

	bool EnsureSurfacesLocked(uint32_t w, uint32_t h) {
		if (w == 0 || h == 0) return false;
		if (winrtSurface[0] != nullptr && winrtSurface[1] != nullptr && gpuTex[0] && gpuTex[1] && stageTex[0] && stageTex[1] && stageTex[2] && videoW == w && videoH == h) {
			return true;
		}
		EnsureD3D();
		if (!g_d3dDevice || !g_d3dContext) return false;

		winrtSurface[0] = nullptr;
		winrtSurface[1] = nullptr;
		gpuTex[0].Reset();
		gpuTex[1].Reset();
		gpuWriteIdx = 0;
		stageTex[0].Reset();
		stageTex[1].Reset();
		stageTex[2].Reset();
		stageReading = -1;
		stageLatestWritten = -1;
		stageWriteSeq = 0;
		stageMappedSeq = 0;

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
		HRESULT hr1a = g_d3dDevice->CreateTexture2D(&desc, nullptr, &gpuTex[0]);
		HRESULT hr1b = SUCCEEDED(hr1a) ? g_d3dDevice->CreateTexture2D(&desc, nullptr, &gpuTex[1]) : hr1a;
		D3D11_TEXTURE2D_DESC stDesc = desc;
		stDesc.Usage = D3D11_USAGE_STAGING;
		stDesc.BindFlags = 0;
		stDesc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
		HRESULT hr2 = SUCCEEDED(hr1b) ? g_d3dDevice->CreateTexture2D(&stDesc, nullptr, &stageTex[0]) : hr1b;
		HRESULT hr3 = SUCCEEDED(hr2) ? g_d3dDevice->CreateTexture2D(&stDesc, nullptr, &stageTex[1]) : hr2;
		HRESULT hr4 = SUCCEEDED(hr3) ? g_d3dDevice->CreateTexture2D(&stDesc, nullptr, &stageTex[2]) : hr3;
		LeaveCriticalSection(&g_d3dLock);

		if (FAILED(hr1a) || FAILED(hr1b) || FAILED(hr2) || FAILED(hr3) || FAILED(hr4) || !gpuTex[0] || !gpuTex[1] || !stageTex[0] || !stageTex[1] || !stageTex[2])
			return false;

		for (int gi = 0; gi < 2; ++gi) {
			Microsoft::WRL::ComPtr<IDXGISurface> dxgiSurf;
			if (FAILED(gpuTex[gi].As(&dxgiSurf)) || !dxgiSurf)
				return false;
			winrtSurface[gi] = Windows::Graphics::DirectX::Direct3D11::CreateDirect3DSurface(dxgiSurf.Get());
			if (winrtSurface[gi] == nullptr)
				return false;
		}

		videoW = w;
		videoH = h;
		videoWAtomic.store(w, std::memory_order_release);
		videoHAtomic.store(h, std::memory_order_release);
		size_t byteCount = (size_t)w * (size_t)h * 4u;
		hasNewFrameAtomic.store(false, std::memory_order_release);
		EnterCriticalSection(&bufLock);
		pixelBuf[0].assign(byteCount, 0);
		pixelBuf[1].assign(byteCount, 0);
		if (pumpBuf.size() != byteCount) {
			pumpBuf.assign(byteCount, 0);
		}
		frontBuf = 0;
		bufSwapRB[0] = false;
		bufSwapRB[1] = false;
		hasNewFrame = false;
		LeaveCriticalSection(&bufLock);
		return true;
	}

	bool CopyVideoFrameToStage(Windows::Media::Playback::MediaPlayer^ mpArg) {
		Windows::Media::Playback::MediaPlayer^ mp = mpArg;
		Windows::Graphics::DirectX::Direct3D11::IDirect3DSurface^ surf = nullptr;
		Microsoft::WRL::ComPtr<ID3D11Texture2D> gpu;
		Microsoft::WRL::ComPtr<ID3D11Texture2D> stWrite;
		int writeIdx = -1;

		EnterCriticalSection(&cs);
		if (closing) {
			LeaveCriticalSection(&cs);
			return false;
		}
		if (mp == nullptr) mp = player;
		if (mp == nullptr) {
			LeaveCriticalSection(&cs);
			return false;
		}
		const bool needSurfInit = (winrtSurface[0] == nullptr || winrtSurface[1] == nullptr || !gpuTex[0] || !gpuTex[1] || !stageTex[0] || !stageTex[1] || !stageTex[2] || videoW == 0 || videoH == 0);
		try {
			auto sess = mp->PlaybackSession;
			if (sess != nullptr) {
				cachedPosMs = sess->Position.Duration / 10000LL;
				cachedPosMsAtomic.store(cachedPosMs, std::memory_order_relaxed);
				if (needSurfInit) {
					uint32_t w = sess->NaturalVideoWidth;
					uint32_t h = sess->NaturalVideoHeight;
					if (w > 0 && h > 0) {
						ClampVideoDims(w, h, maxClampW, maxClampH);
						if (w != videoW || h != videoH || winrtSurface[0] == nullptr || winrtSurface[1] == nullptr || !gpuTex[0] || !gpuTex[1] || !stageTex[0] || !stageTex[1] || !stageTex[2]) {
							bool sizeChanged = (videoW != 0 && (w != videoW || h != videoH));
							EnsureSurfacesLocked(w, h);
							if (sizeChanged) {
								openedPending = true;
								openedPendingAtomic.store(true, std::memory_order_release);
							}
						}
					}
				}
			}
		} catch (...) {}

		writeIdx = 0;
		for (int i = 0; i < 3; ++i) {
			if (i != stageReading && i != stageLatestWritten) {
				writeIdx = i;
				break;
			}
		}
		if (writeIdx == stageReading) {
			writeIdx = (stageReading == 0) ? 1 : 0;
		}
		int gIdx = gpuWriteIdx;
		gpuWriteIdx = (gpuWriteIdx + 1) & 1;
		surf = winrtSurface[gIdx];
		gpu = gpuTex[gIdx];
		stWrite = stageTex[writeIdx];
		LeaveCriticalSection(&cs);

		if (surf == nullptr || !gpu || !stWrite) {
			return false;
		}

		bool copyOk = false;
		EnterCriticalSection(&gpuCopyLock);
		if (!closing) {
			bool mfCopied = false;
			try {
				mp->CopyFrameToVideoSurface(surf);
				mfCopied = true;
			} catch (...) {}
			if (mfCopied) {
				EnterCriticalSection(&g_d3dLock);
				if (g_d3dContext) {
					g_d3dContext->CopyResource(stWrite.Get(), gpu.Get());
					g_d3dContext->Flush();
					copyOk = true;
				}
				LeaveCriticalSection(&g_d3dLock);
			}
		}
		LeaveCriticalSection(&gpuCopyLock);

		if (copyOk) {
			EnterCriticalSection(&cs);
			if (!closing && stageTex[writeIdx].Get() == stWrite.Get()) {
				stageLatestWritten = writeIdx;
				stageWriteSeq++;
			}
			LeaveCriticalSection(&cs);
			if (frameEvent != nullptr) {
				SetEvent(frameEvent);
			}
		}
		return copyOk;
	}

	void MapLatestStageToCpu() {
		Microsoft::WRL::ComPtr<ID3D11Texture2D> stRead;
		int readIdx = -1;
		uint64_t seq = 0;
		uint32_t capW = 0;
		uint32_t capH = 0;

		EnterCriticalSection(&cs);
		if (closing || stageLatestWritten < 0 || stageWriteSeq == stageMappedSeq) {
			LeaveCriticalSection(&cs);
			return;
		}
		readIdx = stageLatestWritten;
		seq = stageWriteSeq;
		stageReading = readIdx;
		stRead = stageTex[readIdx];
		capW = videoW;
		capH = videoH;
		LeaveCriticalSection(&cs);

		if (!stRead || capW == 0 || capH == 0) {
			EnterCriticalSection(&cs);
			stageReading = -1;
			LeaveCriticalSection(&cs);
			return;
		}

		size_t needed = (size_t)capW * (size_t)capH * 4u;
		if (pumpBuf.size() != needed) {
			pumpBuf.resize(needed);
		}

		bool swapNow = wantSwapRB.load(std::memory_order_relaxed);
		D3D11_MAPPED_SUBRESOURCE mapped = {};
		bool isMapped = false;
		for (int attempt = 0; attempt < 28; ++attempt) {
			if (closing) break;
			HRESULT mapHr = E_FAIL;
			EnterCriticalSection(&g_d3dLock);
			if (g_d3dContext) {
				mapHr = g_d3dContext->Map(stRead.Get(), 0, D3D11_MAP_READ, D3D11_MAP_FLAG_DO_NOT_WAIT, &mapped);
				if (SUCCEEDED(mapHr)) {
					isMapped = true;
				}
			}
			LeaveCriticalSection(&g_d3dLock);
			if (isMapped || mapHr != DXGI_ERROR_WAS_STILL_DRAWING) break;
			if (attempt < 24) {
				SwitchToThread();
			} else {
				Sleep(1);
			}
		}

		bool mappedOk = false;
		if (isMapped) {
			if (!closing && mapped.pData != nullptr) {
				const uint32_t rowBytes = capW * 4u;
				if (rowCache.size() != capW) {
					rowCache.resize(capW);
				}
				const uint8_t* srcBase = (const uint8_t*)mapped.pData;
				uint8_t* dstBase = pumpBuf.data();
				const uint32_t* s32 = rowCache.data();
				if (g_isXboxConsole) {
					const uint8_t* lut = g_studioToFullLut;
					for (uint32_t y = 0; y < capH; ++y) {
						memcpy(rowCache.data(), srcBase + (size_t)y * mapped.RowPitch, rowBytes);
						uint32_t* d32 = (uint32_t*)(dstBase + (size_t)y * rowBytes);
						if (swapNow) {
							for (uint32_t x = 0; x < capW; ++x) {
								uint32_t px = s32[x];
								uint32_t b = lut[px & 0xFFu];
								uint32_t g = lut[(px >> 8) & 0xFFu];
								uint32_t r = lut[(px >> 16) & 0xFFu];
								d32[x] = 0xFF000000u | (b << 16) | (g << 8) | r;
							}
						} else {
							for (uint32_t x = 0; x < capW; ++x) {
								uint32_t px = s32[x];
								uint32_t b = lut[px & 0xFFu];
								uint32_t g = lut[(px >> 8) & 0xFFu];
								uint32_t r = lut[(px >> 16) & 0xFFu];
								d32[x] = 0xFF000000u | (r << 16) | (g << 8) | b;
							}
						}
					}
				} else {
					const size_t qwordsPerRow = rowBytes >> 3;
					const bool hasTailPixel = (rowBytes & 4u) != 0;
					const uint64_t* s64 = (const uint64_t*)rowCache.data();
					for (uint32_t y = 0; y < capH; ++y) {
						memcpy(rowCache.data(), srcBase + (size_t)y * mapped.RowPitch, rowBytes);
						uint8_t* dRow = dstBase + (size_t)y * rowBytes;
						uint64_t* d64 = (uint64_t*)dRow;
						if (swapNow) {
							for (size_t i = 0; i < qwordsPerRow; ++i) {
								uint64_t px64 = s64[i];
								d64[i] = 0xFF000000FF000000ULL
									| (px64 & 0x0000FF000000FF00ULL)
									| ((px64 & 0x00FF000000FF0000ULL) >> 16)
									| ((px64 & 0x000000FF000000FFULL) << 16);
							}
							if (hasTailPixel) {
								uint32_t* d32 = (uint32_t*)dRow;
								uint32_t px = s32[capW - 1];
								d32[capW - 1] = 0xFF000000u
									| (px & 0x0000FF00u)
									| ((px & 0x00FF0000u) >> 16)
									| ((px & 0x000000FFu) << 16);
							}
						} else {
							for (size_t i = 0; i < qwordsPerRow; ++i) {
								d64[i] = s64[i] | 0xFF000000FF000000ULL;
							}
							if (hasTailPixel) {
								uint32_t* d32 = (uint32_t*)dRow;
								d32[capW - 1] = s32[capW - 1] | 0xFF000000u;
							}
						}
					}
				}
				mappedOk = true;
			}

			EnterCriticalSection(&g_d3dLock);
			if (g_d3dContext) {
				g_d3dContext->Unmap(stRead.Get(), 0);
			}
			LeaveCriticalSection(&g_d3dLock);
		}

		EnterCriticalSection(&cs);
		stageReading = -1;
		if (mappedOk && !closing && stageTex[readIdx].Get() == stRead.Get()) {
			stageMappedSeq = seq;
		} else {
			mappedOk = false;
		}
		LeaveCriticalSection(&cs);

		if (!mappedOk) return;

		EnterCriticalSection(&bufLock);
		int back = 1 - frontBuf;
		if (!closing && pixelBuf[back].size() == needed) {
			pixelBuf[back].swap(pumpBuf);
			bufSwapRB[back] = swapNow;
			frontBuf = back;
			hasNewFrame = true;
			hasNewFrameAtomic.store(true, std::memory_order_release);
		}
		LeaveCriticalSection(&bufLock);
	}

	void StartPumpLocked(const std::shared_ptr<PlayerSlot>& selfShared) {
		if (pumpStarted || closing) return;
		pumpStarted = true;
		std::thread([self = selfShared]() mutable {
			RoInitialize(RO_INIT_MULTITHREADED);
			ULONGLONG lastStageTick = GetTickCount64();
			ULONGLONG lastRealFrameTick = lastStageTick;
			ULONGLONG lastStallKickTick = 0;
			int64_t lastRealFramePosMs = -1;
			uint64_t lastSeenWriteSeq = 0;
			for (;;) {
				HANDLE evt = self->frameEvent;
				if (evt != nullptr) {
					WaitForSingleObjectEx(evt, 16, FALSE);
				} else {
					Sleep(16);
				}

				std::deque<PlayerCmd> pendingCmds;
				Windows::Media::Playback::MediaPlayer^ mp = nullptr;
				bool shouldExit = false;
				bool shouldPollFallback = false;
				bool needMap = false;

				EnterCriticalSection(&self->cs);
				shouldExit = self->closing;
				if (!shouldExit) {
					mp = self->player;
					if (self->prewarmPending && self->isOpened && self->prewarmStartTick > 0 &&
						(GetTickCount64() - self->prewarmStartTick) >= 700ULL) {
						self->prewarmPending = false;
						if (!self->wantPlay || self->paused) {
							self->cachedPosMs = 0;
							self->hasPendingSeek = false;
							self->EnqueueCmdLocked(CMD_PAUSE_AT_ZERO, 0, 0.0);
						} else {
							self->EnqueueCmdLocked(CMD_VOLUME, 0, self->volume);
						}
					}
					if (!self->cmdQueue.empty()) {
						pendingCmds.swap(self->cmdQueue);
					}
					if (self->stageWriteSeq != lastSeenWriteSeq) {
						lastSeenWriteSeq = self->stageWriteSeq;
						lastStageTick = GetTickCount64();
						lastRealFrameTick = lastStageTick;
						lastRealFramePosMs = self->cachedPosMs;
					}
					if (self->stageLatestWritten >= 0 && self->stageWriteSeq != self->stageMappedSeq) {
						needMap = true;
					}
					if (mp != nullptr && self->isOpened && self->wantPlay && !self->paused) {
						ULONGLONG nowTick = GetTickCount64();
						if (nowTick - lastStageTick >= 150ULL) {
							shouldPollFallback = true;
						}
					}
				}
				LeaveCriticalSection(&self->cs);

				if (shouldExit) break;

				if (!pendingCmds.empty() && mp != nullptr) {
					for (const auto& cmd : pendingCmds) {
						double liveVol = 1.0;
						EnterCriticalSection(&self->cs);
						bool canRun = !self->closing && (self->player == mp) && (cmd.type == CMD_VOLUME || self->isOpened);
						liveVol = self->volume;
						LeaveCriticalSection(&self->cs);
						if (!canRun) continue;

						try {
							switch (cmd.type) {
								case CMD_PLAY:
									mp->Play();
									break;
								case CMD_PAUSE:
									mp->Pause();
									break;
								case CMD_STOP: {
									mp->Pause();
									auto sess = mp->PlaybackSession;
									if (sess != nullptr) {
										Windows::Foundation::TimeSpan ts;
										ts.Duration = 0;
										sess->Position = ts;
									}
									break;
								}
								case CMD_PAUSE_AT_ZERO: {
									mp->Pause();
									auto sess = mp->PlaybackSession;
									if (sess != nullptr) {
										Windows::Foundation::TimeSpan ts;
										ts.Duration = 0;
										sess->Position = ts;
									}
									mp->Volume = liveVol;
									break;
								}
								case CMD_SEEK: {
									auto sess = mp->PlaybackSession;
									if (sess != nullptr) {
										Windows::Foundation::TimeSpan ts;
										ts.Duration = cmd.i64Val * 10000LL;
										sess->Position = ts;
									}
									break;
								}
								case CMD_RATE: {
									auto sess = mp->PlaybackSession;
									if (sess != nullptr) {
										sess->PlaybackRate = cmd.dVal;
									}
									break;
								}
								case CMD_VOLUME:
									mp->Volume = cmd.dVal;
									break;
							}
						} catch (...) {}
					}
				}

				if (shouldPollFallback && mp != nullptr) {
					bool isPlayingNow = false;
					bool needKick = false;
					try {
						auto sess = mp->PlaybackSession;
						if (sess != nullptr && sess->PlaybackState == Windows::Media::Playback::MediaPlaybackState::Playing) {
							int64_t curPos = sess->Position.Duration / 10000LL;
							EnterCriticalSection(&self->cs);
							self->cachedPosMs = curPos;
							self->cachedPosMsAtomic.store(curPos, std::memory_order_relaxed);
							LeaveCriticalSection(&self->cs);
							isPlayingNow = true;
							ULONGLONG nowPoll = GetTickCount64();
							if ((nowPoll - lastRealFrameTick) >= 2000ULL &&
								curPos > (lastRealFramePosMs + 1500LL) &&
								(nowPoll - lastStallKickTick) >= 6000ULL) {
								needKick = true;
								lastStallKickTick = nowPoll;
							}
						}
					} catch (...) {}
					if (needKick) {
						try {
							auto sess = mp->PlaybackSession;
							if (sess != nullptr) {
								sess->Position = sess->Position;
							}
						} catch (...) {}
					}
					lastStageTick = GetTickCount64();
					if (isPlayingNow && self->CopyVideoFrameToStage(mp)) {
						EnterCriticalSection(&self->cs);
						lastSeenWriteSeq = self->stageWriteSeq;
						needMap = (self->stageLatestWritten >= 0 && self->stageWriteSeq != self->stageMappedSeq);
						LeaveCriticalSection(&self->cs);
					}
				}

				if (needMap) {
					self->MapLatestStageToCpu();
				}
			}
			std::vector<uint8_t>().swap(self->pumpBuf);
			std::vector<uint32_t>().swap(self->rowCache);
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
						const int concurrentOthers = hxvlc_uwp_native::g_activeVideoCount.load(std::memory_order_relaxed);
						self->maxClampW = (concurrentOthers >= 2) ? 960u : 1280u;
						self->maxClampH = (concurrentOthers >= 2) ? 540u : 720u;
						ClampVideoDims(w, h, self->maxClampW, self->maxClampH);
						self->EnsureSurfacesLocked(w, h);
						self->durationMs = sess->NaturalDuration.Duration / 10000LL;
						self->durationMsAtomic.store(self->durationMs, std::memory_order_relaxed);
						sess->PlaybackRate = self->rate;
						sender->Volume = self->volume;
						sender->IsLoopingEnabled = self->loopEnabled;
						if (self->cachedPosMs > 0) {
							Windows::Foundation::TimeSpan ts;
							ts.Duration = self->cachedPosMs * 10000LL;
							sess->Position = ts;
						}
						self->hasPendingSeek = false;
						self->prewarmStartTick = GetTickCount64();
						self->isOpened = true;
						self->openedPending = true;
						self->openedPendingAtomic.store(true, std::memory_order_release);
						self->UpdateActiveCountLocked();
						if (self->wantPlay && !self->paused) {
							self->prewarmPending = false;
							if (self->cachedPosMs == 0 && self->playRequestTick > 0) {
								ULONGLONG nowTick = GetTickCount64();
								int64_t catchupMs = (nowTick > self->playRequestTick) ? (int64_t)(nowTick - self->playRequestTick) : 0;
								if (catchupMs >= 45 && catchupMs <= 4000 && (self->durationMs <= 0 || catchupMs < self->durationMs - 200)) {
									Windows::Foundation::TimeSpan catchTs;
									catchTs.Duration = catchupMs * 10000LL;
									sess->Position = catchTs;
									self->cachedPosMs = catchupMs;
									self->cachedPosMsAtomic.store(catchupMs, std::memory_order_relaxed);
								}
							}
							self->playRequestTick = 0;
							sender->AutoPlay = true;
							sender->Volume = self->volume;
							sender->Play();
						} else {
							self->prewarmPending = true;
							sender->AutoPlay = false;
							sender->Volume = 0.0;
							sender->Play();
						}
					} catch (...) {}
				}
				LeaveCriticalSection(&self->cs);
			});

		tokFrame = mp->VideoFrameAvailable += ref new Windows::Foundation::TypedEventHandler<
			Windows::Media::Playback::MediaPlayer^, Platform::Object^>(
			[weakSlot](Windows::Media::Playback::MediaPlayer^ sender, Platform::Object^) {
				auto self = weakSlot.lock();
				if (!self || self->closing) return;
				bool captured = self->CopyVideoFrameToStage(sender);
				if (captured) {
					EnterCriticalSection(&self->cs);
					if (!self->closing && self->prewarmPending) {
						self->prewarmPending = false;
						if (!self->wantPlay || self->paused) {
							self->cachedPosMs = 0;
							self->hasPendingSeek = false;
							self->EnqueueCmdLocked(CMD_PAUSE_AT_ZERO, 0, 0.0);
						} else {
							self->EnqueueCmdLocked(CMD_VOLUME, 0, self->volume);
						}
					}
					LeaveCriticalSection(&self->cs);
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
					self->endedPendingAtomic.store(true, std::memory_order_release);
					self->UpdateActiveCountLocked();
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
					self->failedPendingAtomic.store(true, std::memory_order_release);
					self->UpdateActiveCountLocked();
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

	// Zero COM/WinRT work on main thread: worker acquires pre-warmed MediaPlayer during LoadPath/LoadBytes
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
	Windows::Media::Core::MediaSource^ mediaSrc = nullptr;
	Windows::Graphics::DirectX::Direct3D11::IDirect3DSurface^ surf0 = nullptr;
	Windows::Graphics::DirectX::Direct3D11::IDirect3DSurface^ surf1 = nullptr;
	Microsoft::WRL::ComPtr<ID3D11Texture2D> gpu0;
	Microsoft::WRL::ComPtr<ID3D11Texture2D> gpu1;
	Microsoft::WRL::ComPtr<ID3D11Texture2D> st0;
	Microsoft::WRL::ComPtr<ID3D11Texture2D> st1;
	Microsoft::WRL::ComPtr<ID3D11Texture2D> st2;
	std::vector<uint8_t> pb0;
	std::vector<uint8_t> pb1;
	bool hadTokens = false;
	auto tOpen = slot->tokOpened;
	auto tFrame = slot->tokFrame;
	auto tEnd = slot->tokEnded;
	auto tFail = slot->tokFailed;

	EnterCriticalSection(&slot->cs);
	slot->closing = true;
	slot->wantPlay = false;
	slot->playRequestTick = 0;
	slot->UpdateActiveCountLocked();
	slot->cmdQueue.clear();
	mp = slot->player;
	slot->player = nullptr;
	mediaSrc = slot->mediaSource;
	slot->mediaSource = nullptr;
	hadTokens = slot->hasTokens;
	slot->hasTokens = false;
	surf0 = slot->winrtSurface[0];
	surf1 = slot->winrtSurface[1];
	slot->winrtSurface[0] = nullptr;
	slot->winrtSurface[1] = nullptr;
	gpu0.Swap(slot->gpuTex[0]);
	gpu1.Swap(slot->gpuTex[1]);
	st0.Swap(slot->stageTex[0]);
	st1.Swap(slot->stageTex[1]);
	st2.Swap(slot->stageTex[2]);
	slot->stageReading = -1;
	slot->stageLatestWritten = -1;
	slot->stageWriteSeq = 0;
	slot->stageMappedSeq = 0;
	LeaveCriticalSection(&slot->cs);

	slot->hasNewFrameAtomic.store(false, std::memory_order_release);
	slot->openedPendingAtomic.store(false, std::memory_order_release);
	slot->endedPendingAtomic.store(false, std::memory_order_release);
	slot->failedPendingAtomic.store(false, std::memory_order_release);
	EnterCriticalSection(&slot->bufLock);
	slot->hasNewFrame = false;
	pb0.swap(slot->pixelBuf[0]);
	pb1.swap(slot->pixelBuf[1]);
	LeaveCriticalSection(&slot->bufLock);

	if (slot->frameEvent != nullptr) {
		SetEvent(slot->frameEvent);
	}

	if (mp != nullptr || mediaSrc != nullptr || surf0 != nullptr || surf1 != nullptr || gpu0 || gpu1 || st0 || st1 || st2 || !pb0.empty() || !pb1.empty()) {
		// Move all D3D11/COM/MediaPlayer/MediaSource/buffer teardown off main thread
		std::thread([mp, mediaSrc, surf0, surf1, gpu0, gpu1, st0, st1, st2, pb0 = std::move(pb0), pb1 = std::move(pb1), hadTokens, tOpen, tFrame, tEnd, tFail]() mutable {
			try {
				if (mp != nullptr) {
					if (hadTokens) {
						mp->MediaOpened -= tOpen;
						mp->VideoFrameAvailable -= tFrame;
						mp->MediaEnded -= tEnd;
						mp->MediaFailed -= tFail;
					}
					mp->Pause();
					mp->Source = nullptr;
					delete mp;
				}
				if (mediaSrc != nullptr) {
					delete mediaSrc;
				}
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
	Windows::Media::Playback::MediaPlayer^ mp = AcquireWarmOrNewPlayer();
	if (mp == nullptr) {
		try {
			mp = ref new Windows::Media::Playback::MediaPlayer();
			mp->IsVideoFrameServerEnabled = true;
			mp->AutoPlay = false;
			try { mp->CommandManager->IsEnabled = false; } catch (...) {}
		} catch (...) {
			return false;
		}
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
	slot->maxClampW = 1280u;
	slot->maxClampH = 720u;
	slot->prewarmPending = !(slot->wantPlay && !slot->paused);
	slot->UpdateActiveCountLocked();
	slot->prewarmStartTick = 0;
	slot->playRequestTick = 0;
	slot->hasPendingSeek = false;
	slot->loopEnabled = loop;
	slot->openedPending = false;
	slot->endedPending = false;
	slot->failedPending = false;
	slot->durationMs = 0;
	slot->cachedPosMs = 0;
	slot->openedPendingAtomic.store(false, std::memory_order_release);
	slot->endedPendingAtomic.store(false, std::memory_order_release);
	slot->failedPendingAtomic.store(false, std::memory_order_release);
	slot->durationMsAtomic.store(0, std::memory_order_relaxed);
	slot->cachedPosMsAtomic.store(0, std::memory_order_relaxed);
	slot->stageReading = -1;
	slot->stageLatestWritten = -1;
	slot->stageWriteSeq = 0;
	slot->stageMappedSeq = 0;
	slot->cmdQueue.clear();
	LeaveCriticalSection(&slot->cs);

	slot->hasNewFrameAtomic.store(false, std::memory_order_release);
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
			if (!self->closing && self->loadGeneration == gen) {
				self->failedPending = true;
				self->failedPendingAtomic.store(true, std::memory_order_release);
			}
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

		Windows::Media::Core::MediaSource^ prevSrc = nullptr;
		EnterCriticalSection(&self->cs);
		if (!self->closing && self->player != nullptr && self->loadGeneration == gen) {
			if (mediaSrc != nullptr) {
				try {
					const bool immediatePlay = (self->wantPlay && !self->paused);
					self->prewarmPending = !immediatePlay;
					if (immediatePlay && self->playRequestTick == 0) {
						self->playRequestTick = GetTickCount64();
					}
					self->player->AutoPlay = immediatePlay;
					self->player->IsLoopingEnabled = loop;
					self->player->Volume = immediatePlay ? self->volume : 0.0;
					self->player->Source = mediaSrc;
					prevSrc = self->mediaSource;
					self->mediaSource = mediaSrc;
					mediaSrc = nullptr;
					if (immediatePlay) {
						self->player->Play();
					}
				} catch (...) {
					self->failedPending = true;
					self->failedPendingAtomic.store(true, std::memory_order_release);
				}
			} else {
				self->failedPending = true;
				self->failedPendingAtomic.store(true, std::memory_order_release);
			}
		}
		LeaveCriticalSection(&self->cs);
		if (prevSrc != nullptr) {
			try { delete prevSrc; } catch (...) {}
		}
		if (mediaSrc != nullptr) {
			try { delete mediaSrc; } catch (...) {}
		}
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
	slot->maxClampW = 1280u;
	slot->maxClampH = 720u;
	slot->prewarmPending = !(slot->wantPlay && !slot->paused);
	slot->UpdateActiveCountLocked();
	slot->prewarmStartTick = 0;
	slot->playRequestTick = 0;
	slot->hasPendingSeek = false;
	slot->loopEnabled = loop;
	slot->openedPending = false;
	slot->endedPending = false;
	slot->failedPending = false;
	slot->durationMs = 0;
	slot->cachedPosMs = 0;
	slot->openedPendingAtomic.store(false, std::memory_order_release);
	slot->endedPendingAtomic.store(false, std::memory_order_release);
	slot->failedPendingAtomic.store(false, std::memory_order_release);
	slot->durationMsAtomic.store(0, std::memory_order_relaxed);
	slot->cachedPosMsAtomic.store(0, std::memory_order_relaxed);
	slot->stageReading = -1;
	slot->stageLatestWritten = -1;
	slot->stageWriteSeq = 0;
	slot->stageMappedSeq = 0;
	slot->cmdQueue.clear();
	LeaveCriticalSection(&slot->cs);

	slot->hasNewFrameAtomic.store(false, std::memory_order_release);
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
			if (!self->closing && self->loadGeneration == gen) {
				self->failedPending = true;
				self->failedPendingAtomic.store(true, std::memory_order_release);
			}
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

		Windows::Media::Core::MediaSource^ prevSrc = nullptr;
		EnterCriticalSection(&self->cs);
		if (!self->closing && self->player != nullptr && self->loadGeneration == gen) {
			if (mediaSrc != nullptr) {
				try {
					const bool immediatePlay = (self->wantPlay && !self->paused);
					self->prewarmPending = !immediatePlay;
					if (immediatePlay && self->playRequestTick == 0) {
						self->playRequestTick = GetTickCount64();
					}
					self->player->AutoPlay = immediatePlay;
					self->player->IsLoopingEnabled = loop;
					self->player->Volume = immediatePlay ? self->volume : 0.0;
					self->player->Source = mediaSrc;
					prevSrc = self->mediaSource;
					self->mediaSource = mediaSrc;
					mediaSrc = nullptr;
					if (immediatePlay) self->player->Play();
				} catch (...) {
					self->failedPending = true;
					self->failedPendingAtomic.store(true, std::memory_order_release);
				}
			} else {
				self->failedPending = true;
				self->failedPendingAtomic.store(true, std::memory_order_release);
			}
		}
		LeaveCriticalSection(&self->cs);
		if (prevSrc != nullptr) {
			try { delete prevSrc; } catch (...) {}
		}
		if (mediaSrc != nullptr) {
			try { delete mediaSrc; } catch (...) {}
		}
	}).detach();

	return true;
}

static void NudgeAllPlayingVideos(int deltaMs)
{
	if (deltaMs == 0) return;
	EnsureLocks();
	std::vector<std::shared_ptr<PlayerSlot>> slots;
	EnterCriticalSection(&g_mapLock);
	for (auto& kv : g_players) {
		if (kv.second) slots.push_back(kv.second);
	}
	LeaveCriticalSection(&g_mapLock);

	for (auto& slot : slots) {
		EnterCriticalSection(&slot->cs);
		if (!slot->closing && slot->isOpened && slot->wantPlay && !slot->paused) {
			int64_t newPos = slot->cachedPosMs + (int64_t)deltaMs;
			if (newPos < 0) newPos = 0;
			if (slot->durationMs > 100 && newPos > slot->durationMs - 50) {
				newPos = slot->durationMs - 50;
			}
			slot->cachedPosMs = newPos;
			slot->cachedPosMsAtomic.store(newPos, std::memory_order_relaxed);
			slot->hasPendingSeek = true;
			slot->EnqueueCmdLocked(CMD_SEEK, newPos, 0.0);
		}
		LeaveCriticalSection(&slot->cs);
	}
}

} // namespace hxvlc_uwp_native
')
class UWPVideoBackend
{
	public static function warmupAsync():Void
	{
		untyped __cpp__('hxvlc_uwp_native::ReplenishWarmPoolAsync()');
	}

	public static function nudgeAllPlayingVideos(deltaMs:Int):Void
	{
		untyped __cpp__('hxvlc_uwp_native::NudgeAllPlayingVideos({0})', deltaMs);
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
		slot->prewarmPending = false;
		if (!slot->closing && !slot->isOpened && slot->playRequestTick == 0) {
			slot->playRequestTick = GetTickCount64();
		}
		slot->UpdateActiveCountLocked();
		if (!slot->closing && slot->isOpened) {
			slot->EnqueueCmdLocked(hxvlc_uwp_native::CMD_VOLUME, 0, slot->volume);
			slot->EnqueueCmdLocked(hxvlc_uwp_native::CMD_PLAY, 0, 0.0);
		}
		LeaveCriticalSection(&slot->cs);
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
		slot->playRequestTick = 0;
		slot->UpdateActiveCountLocked();
		if (!slot->closing && slot->isOpened) {
			if (slot->prewarmPending && slot->stageWriteSeq == 0) {
				slot->EnqueueCmdLocked(hxvlc_uwp_native::CMD_VOLUME, 0, 0.0);
			} else {
				slot->prewarmPending = false;
				slot->EnqueueCmdLocked(hxvlc_uwp_native::CMD_PAUSE, 0, 0.0);
			}
		}
		LeaveCriticalSection(&slot->cs);
	')
	public static function pause(id:Int):Void {}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return;
		EnterCriticalSection(&slot->cs);
		slot->wantPlay = true;
		slot->paused = false;
		slot->prewarmPending = false;
		if (!slot->closing && !slot->isOpened && slot->playRequestTick == 0) {
			slot->playRequestTick = GetTickCount64();
		}
		slot->UpdateActiveCountLocked();
		if (!slot->closing && slot->isOpened) {
			slot->EnqueueCmdLocked(hxvlc_uwp_native::CMD_VOLUME, 0, slot->volume);
			slot->EnqueueCmdLocked(hxvlc_uwp_native::CMD_PLAY, 0, 0.0);
		}
		LeaveCriticalSection(&slot->cs);
	')
	public static function resume(id:Int):Void {}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return;
		EnterCriticalSection(&slot->cs);
		slot->wantPlay = false;
		slot->paused = false;
		slot->playRequestTick = 0;
		slot->cachedPosMs = 0;
		slot->cachedPosMsAtomic.store(0, std::memory_order_relaxed);
		slot->hasPendingSeek = false;
		slot->UpdateActiveCountLocked();
		if (!slot->closing && slot->isOpened) {
			slot->EnqueueCmdLocked(hxvlc_uwp_native::CMD_STOP, 0, 0.0);
		}
		LeaveCriticalSection(&slot->cs);
	')
	public static function stop(id:Int):Void {}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return false;
		return slot->isPlayingAtomic.load(std::memory_order_relaxed);
	')
	public static function isPlaying(id:Int):Bool
	{
		return false;
	}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return 0;
		return (int)slot->videoWAtomic.load(std::memory_order_acquire);
	')
	public static function getWidth(id:Int):Int
	{
		return 0;
	}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return 0;
		return (int)slot->videoHAtomic.load(std::memory_order_acquire);
	')
	public static function getHeight(id:Int):Int
	{
		return 0;
	}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return false;
		return slot->openedPendingAtomic.exchange(false, std::memory_order_acq_rel);
	')
	public static function pollOpened(id:Int):Bool
	{
		return false;
	}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return false;
		return slot->endedPendingAtomic.exchange(false, std::memory_order_acq_rel);
	')
	public static function pollEnded(id:Int):Bool
	{
		return false;
	}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return false;
		return slot->failedPendingAtomic.exchange(false, std::memory_order_acq_rel);
	')
	public static function pollFailed(id:Int):Bool
	{
		return false;
	}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return;
		slot->wantSwapRB.store(swapRB, std::memory_order_relaxed);
	')
	public static function setSwapRB(id:Int, swapRB:Bool):Void {}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot || outBytes == null()) return false;
		slot->wantSwapRB.store(swapRB, std::memory_order_relaxed);
		if (!slot->hasNewFrameAtomic.load(std::memory_order_acquire)) return false;
		if (!TryEnterCriticalSection(&slot->bufLock)) return false;
		bool copied = false;
		const int idx = slot->frontBuf;
		if (!slot->closing && slot->hasNewFrame && !slot->pixelBuf[idx].empty()) {
			size_t needed = slot->pixelBuf[idx].size();
			if ((size_t)outBytes->length >= needed) {
				uint8_t* dst = (uint8_t*)(outBytes->GetBase());
				const uint8_t* src = slot->pixelBuf[idx].data();
				if (slot->bufSwapRB[idx] != swapRB) {
					const uint64_t* src64 = (const uint64_t*)src;
					uint64_t* dst64 = (uint64_t*)dst;
					size_t qwords = needed >> 3;
					for (size_t i = 0; i < qwords; ++i) {
						uint64_t px64 = src64[i];
						dst64[i] = 0xFF000000FF000000ULL
							| (px64 & 0x0000FF000000FF00ULL)
							| ((px64 & 0x00FF000000FF0000ULL) >> 16)
							| ((px64 & 0x000000FF000000FFULL) << 16);
					}
					if ((needed & 4u) != 0) {
						const uint32_t* src32 = (const uint32_t*)src;
						uint32_t* dst32 = (uint32_t*)dst;
						size_t lastIdx = (needed >> 2) - 1;
						uint32_t px = src32[lastIdx];
						dst32[lastIdx] = 0xFF000000u
							| (px & 0x0000FF00u)
							| ((px & 0x00FF0000u) >> 16)
							| ((px & 0x000000FFu) << 16);
					}
				} else {
					memcpy(dst, src, needed);
				}
				slot->hasNewFrame = false;
				slot->hasNewFrameAtomic.store(false, std::memory_order_release);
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
		return (int)slot->cachedPosMsAtomic.load(std::memory_order_relaxed);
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
		if (ms == 0 && slot->paused && slot->cachedPosMs <= 50 && !slot->hasPendingSeek) {
			slot->cachedPosMs = 0;
			slot->cachedPosMsAtomic.store(0, std::memory_order_relaxed);
			LeaveCriticalSection(&slot->cs);
			return;
		}
		slot->cachedPosMs = ms;
		slot->cachedPosMsAtomic.store(ms, std::memory_order_relaxed);
		slot->hasPendingSeek = true;
		if (!slot->closing && slot->isOpened) {
			slot->EnqueueCmdLocked(hxvlc_uwp_native::CMD_SEEK, (int64_t)ms, 0.0);
		}
		LeaveCriticalSection(&slot->cs);
	')
	public static function setTimeMs(id:Int, ms:Int):Void {}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return 0;
		return (int)slot->durationMsAtomic.load(std::memory_order_relaxed);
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
		slot->StartPumpLocked(slot);
		if (std::fabs(slot->rate - rate) < 0.0005) {
			LeaveCriticalSection(&slot->cs);
			return;
		}
		slot->rate = rate;
		if (!slot->closing && slot->isOpened) {
			slot->EnqueueCmdLocked(hxvlc_uwp_native::CMD_RATE, 0, rate);
		}
		LeaveCriticalSection(&slot->cs);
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
		slot->StartPumpLocked(slot);
		if (std::fabs(slot->volume - vol) < 0.001) {
			LeaveCriticalSection(&slot->cs);
			return;
		}
		slot->volume = vol;
		if (!slot->closing && slot->player != nullptr) {
			slot->EnqueueCmdLocked(hxvlc_uwp_native::CMD_VOLUME, 0, vol);
		}
		LeaveCriticalSection(&slot->cs);
	')
	public static function setVolume(id:Int, vol:Float):Void {}
}
#end
