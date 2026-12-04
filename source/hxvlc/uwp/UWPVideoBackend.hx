package hxvlc.uwp;

#if winrt
import haxe.io.BytesData;

@:cppFileCode('
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <Windows.h>
#include <d3d11.h>
#include <d3d11_1.h>
#include <dxgi1_2.h>
#include <wrl/client.h>
#include <windows.graphics.directx.direct3d11.interop.h>
#include <memory>
#include <map>
#include <string>
#include <vector>
#include <thread>
#include <stdio.h>
#include <stdint.h>

#pragma comment(lib, "d3d11.lib")
#pragma comment(lib, "dxgi.lib")

namespace hxvlc_uwp_native {

static INIT_ONCE g_initOnce = INIT_ONCE_STATIC_INIT;
static Microsoft::WRL::ComPtr<ID3D11Device> g_d3dDevice;
static Microsoft::WRL::ComPtr<ID3D11DeviceContext> g_d3dContext;
static CRITICAL_SECTION g_d3dLock;
static CRITICAL_SECTION g_mapLock;
static int g_nextId = 1;

static BOOL CALLBACK InitOnceCallback(PINIT_ONCE, PVOID, PVOID*)
{
	InitializeCriticalSection(&g_d3dLock);
	InitializeCriticalSection(&g_mapLock);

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

static void EnsureGlobals()
{
	InitOnceExecuteOnce(&g_initOnce, InitOnceCallback, nullptr, nullptr);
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

struct PlayerSlot {
	CRITICAL_SECTION cs;
	Windows::Media::Playback::MediaPlayer^ player = nullptr;
	Windows::Graphics::DirectX::Direct3D11::IDirect3DSurface^ winrtSurface = nullptr;
	Microsoft::WRL::ComPtr<ID3D11Texture2D> gpuTex;
	Microsoft::WRL::ComPtr<ID3D11Texture2D> stageTex;

	Windows::Foundation::EventRegistrationToken tokOpened{};
	Windows::Foundation::EventRegistrationToken tokFrame{};
	Windows::Foundation::EventRegistrationToken tokEnded{};
	Windows::Foundation::EventRegistrationToken tokFailed{};
	bool hasTokens = false;

	std::vector<uint8_t> pixelBuf;
	uint32_t videoW = 0;
	uint32_t videoH = 0;
	int64_t durationMs = 0;

	bool closing = false;
	bool isOpened = false;
	bool wantPlay = false;
	bool paused = false;
	bool openedPending = false;
	bool endedPending = false;
	bool failedPending = false;
	bool hasNewFrame = false;
	double rate = 1.0;
	double volume = 1.0;

	PlayerSlot() { InitializeCriticalSection(&cs); }
	~PlayerSlot() { DeleteCriticalSection(&cs); }

	bool EnsureSurfacesLocked(uint32_t w, uint32_t h) {
		if (w == 0 || h == 0) return false;
		if (winrtSurface != nullptr && gpuTex && stageTex && videoW == w && videoH == h) {
			return true;
		}
		EnsureGlobals();
		if (!g_d3dDevice || !g_d3dContext) return false;

		winrtSurface = nullptr;
		gpuTex.Reset();
		stageTex.Reset();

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
		HRESULT hr2 = SUCCEEDED(hr1) ? g_d3dDevice->CreateTexture2D(&stDesc, nullptr, &stageTex) : hr1;
		LeaveCriticalSection(&g_d3dLock);

		if (FAILED(hr1) || FAILED(hr2) || !gpuTex || !stageTex)
			return false;

		Microsoft::WRL::ComPtr<IDXGISurface> dxgiSurf;
		if (FAILED(gpuTex.As(&dxgiSurf)) || !dxgiSurf)
			return false;

		winrtSurface = Windows::Graphics::DirectX::Direct3D11::CreateDirect3DSurface(dxgiSurf.Get());
		if (winrtSurface == nullptr)
			return false;

		videoW = w;
		videoH = h;
		pixelBuf.assign((size_t)w * (size_t)h * 4u, 0);
		return true;
	}
};

static std::map<int, std::shared_ptr<PlayerSlot>> g_players;

static std::shared_ptr<PlayerSlot> FindSlot(int id)
{
	EnsureGlobals();
	std::shared_ptr<PlayerSlot> res;
	EnterCriticalSection(&g_mapLock);
	auto it = g_players.find(id);
	if (it != g_players.end()) res = it->second;
	LeaveCriticalSection(&g_mapLock);
	return res;
}

static int CreateSlot()
{
	EnsureGlobals();
	auto slot = std::make_shared<PlayerSlot>();
	try {
		auto mp = ref new Windows::Media::Playback::MediaPlayer();
		mp->IsVideoFrameServerEnabled = true;
		mp->AutoPlay = false;
		slot->player = mp;

		std::weak_ptr<PlayerSlot> weakSlot = slot;

		slot->tokOpened = mp->MediaOpened += ref new Windows::Foundation::TypedEventHandler<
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
						if (w > 1920 || h > 1080) {
							double sx = 1920.0 / (double)w;
							double sy = 1080.0 / (double)h;
							double sc = (sx < sy) ? sx : sy;
							w = ((uint32_t)((double)w * sc)) & ~1u;
							h = ((uint32_t)((double)h * sc)) & ~1u;
							if (w < 2) w = 2;
							if (h < 2) h = 2;
						}
						self->EnsureSurfacesLocked(w, h);
						self->durationMs = sess->NaturalDuration.Duration / 10000LL;
						sess->PlaybackRate = self->rate;
						sender->Volume = self->volume;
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

		slot->tokFrame = mp->VideoFrameAvailable += ref new Windows::Foundation::TypedEventHandler<
			Windows::Media::Playback::MediaPlayer^, Platform::Object^>(
			[weakSlot](Windows::Media::Playback::MediaPlayer^ sender, Platform::Object^) {
				auto self = weakSlot.lock();
				if (!self) return;
				EnterCriticalSection(&self->cs);
				if (!self->closing && sender != nullptr) {
					try {
						if (self->videoW == 0 || self->videoH == 0) {
							auto sess = sender->PlaybackSession;
							uint32_t w = sess->NaturalVideoWidth;
							uint32_t h = sess->NaturalVideoHeight;
							if (w > 0 && h > 0) self->EnsureSurfacesLocked(w, h);
						}
						if (self->winrtSurface != nullptr && self->gpuTex && self->stageTex && g_d3dContext) {
							EnterCriticalSection(&g_d3dLock);
							try {
								sender->CopyFrameToVideoSurface(self->winrtSurface);
								g_d3dContext->CopyResource(self->stageTex.Get(), self->gpuTex.Get());
								D3D11_MAPPED_SUBRESOURCE mapped = {};
								if (SUCCEEDED(g_d3dContext->Map(self->stageTex.Get(), 0, D3D11_MAP_READ, 0, &mapped))) {
									const uint32_t rowBytes = self->videoW * 4u;
									uint8_t* dst = self->pixelBuf.data();
									const uint8_t* src = (const uint8_t*)mapped.pData;
									for (uint32_t y = 0; y < self->videoH; ++y) {
										memcpy(dst + (size_t)y * rowBytes, src + (size_t)y * mapped.RowPitch, rowBytes);
									}
									g_d3dContext->Unmap(self->stageTex.Get(), 0);
									self->hasNewFrame = true;
								}
							} catch (...) {}
							LeaveCriticalSection(&g_d3dLock);
						}
					} catch (...) {}
				}
				LeaveCriticalSection(&self->cs);
			});

		slot->tokEnded = mp->MediaEnded += ref new Windows::Foundation::TypedEventHandler<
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

		slot->tokFailed = mp->MediaFailed += ref new Windows::Foundation::TypedEventHandler<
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

		slot->hasTokens = true;
	} catch (...) {
		return 0;
	}

	EnterCriticalSection(&g_mapLock);
	int id = g_nextId++;
	g_players[id] = slot;
	LeaveCriticalSection(&g_mapLock);
	return id;
}

static void DestroySlot(int id)
{
	EnsureGlobals();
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
	EnterCriticalSection(&slot->cs);
	slot->closing = true;
	slot->wantPlay = false;
	mp = slot->player;
	slot->player = nullptr;
	slot->winrtSurface = nullptr;
	slot->gpuTex.Reset();
	slot->stageTex.Reset();
	slot->pixelBuf.clear();
	LeaveCriticalSection(&slot->cs);

	if (mp != nullptr) {
		try {
			if (slot->hasTokens) {
				mp->MediaOpened -= slot->tokOpened;
				mp->VideoFrameAvailable -= slot->tokFrame;
				mp->MediaEnded -= slot->tokEnded;
				mp->MediaFailed -= slot->tokFailed;
				slot->hasTokens = false;
			}
			mp->Pause();
			mp->Source = nullptr;
			delete mp;
		} catch (...) {}
	}
}

static bool LoadPath(int id, const char* utf8Path, bool loop)
{
	auto slot = FindSlot(id);
	if (!slot || !utf8Path || !*utf8Path) return false;

	std::wstring wpath = Utf8ToWide(utf8Path);
	if (wpath.empty()) return false;

	EnterCriticalSection(&slot->cs);
	if (slot->closing || slot->player == nullptr) {
		LeaveCriticalSection(&slot->cs);
		return false;
	}
	slot->isOpened = false;
	slot->openedPending = false;
	slot->endedPending = false;
	slot->failedPending = false;
	slot->hasNewFrame = false;
	slot->durationMs = 0;
	try {
		slot->player->IsLoopingEnabled = loop;
	} catch (...) {}
	LeaveCriticalSection(&slot->cs);

	// Check if URI (ms-appx://, http://, https://, file://)
	if (wpath.find(L"://") != std::wstring::npos) {
		try {
			auto uri = ref new Windows::Foundation::Uri( ref new Platform::String(wpath.c_str()) );
			auto src = Windows::Media::Core::MediaSource::CreateFromUri(uri);
			EnterCriticalSection(&slot->cs);
			if (!slot->closing && slot->player != nullptr) {
				slot->player->Source = src;
			}
			LeaveCriticalSection(&slot->cs);
			return true;
		} catch (...) {
			return false;
		}
	}

	// Check if drive-letter path (e.g. D:/xbox/mods/... or E:/xbox/mods/...)
	bool isDrivePath = (wpath.size() >= 2 && wpath[1] == (wchar_t)58);
	if (!isDrivePath) {
		// Packaged .appx asset path -> normalize to ms-appx:///...
		std::wstring rel = wpath;
		for (auto& c : rel) { if (c == (wchar_t)92) c = (wchar_t)47; }
		while (rel.rfind(L"./", 0) == 0) rel.erase(0, 2);
		while (!rel.empty() && rel[0] == (wchar_t)47) rel.erase(0, 1);
		std::wstring uriStr = L"ms-appx:///" + rel;
		try {
			auto uri = ref new Windows::Foundation::Uri(ref new Platform::String(uriStr.c_str()));
			auto src = Windows::Media::Core::MediaSource::CreateFromUri(uri);
			EnterCriticalSection(&slot->cs);
			if (!slot->closing && slot->player != nullptr) {
				slot->player->Source = src;
			}
			LeaveCriticalSection(&slot->cs);
			return true;
		} catch (...) {
			return false;
		}
	}

	// External USB / LocalFolder drive path: open asynchronously on an MTA std::thread
	// so the UI CoreWindow thread never blocks!
	std::wstring winPath = wpath;
	for (auto& c : winPath) { if (c == (wchar_t)47) c = (wchar_t)92; }
	std::weak_ptr<PlayerSlot> weakSlot = slot;

	std::thread([weakSlot, winPath]() {
		auto self = weakSlot.lock();
		if (!self) return;

		Windows::Media::Core::MediaSource^ mediaSrc = nullptr;
		// 1. Try zero-copy WinRT StorageFile streaming first (handles large USB files & removableStorage broker)
		try {
			auto sf = WaitAsyncWorker(Windows::Storage::StorageFile::GetFileFromPathAsync(ref new Platform::String(winPath.c_str())));
			if (sf != nullptr) {
				mediaSrc = Windows::Media::Core::MediaSource::CreateFromStorageFile(sf);
			}
		} catch (...) {}

		// 2. Fallback to CRT _wfopen -> InMemoryRandomAccessStream
		if (mediaSrc == nullptr) {
			FILE* fp = _wfopen(winPath.c_str(), L"rb");
			if (fp) {
				_fseeki64(fp, 0, SEEK_END);
				int64_t sz = _ftelli64(fp);
				_fseeki64(fp, 0, SEEK_SET);
				if (sz > 0 && sz <= 512LL * 1024LL * 1024LL) {
					std::vector<uint8_t> buf((size_t)sz);
					size_t rd = fread(buf.data(), 1, (size_t)sz, fp);
					fclose(fp);
					fp = nullptr;
					if (rd > 0) {
						try {
							auto memStream = ref new Windows::Storage::Streams::InMemoryRandomAccessStream();
							auto writer = ref new Windows::Storage::Streams::DataWriter(memStream);
							writer->WriteBytes(Platform::ArrayReference<uint8_t>(buf.data(), (unsigned int)rd));
							WaitAsyncWorker(writer->StoreAsync());
							writer->DetachStream();
							memStream->Seek(0);
							mediaSrc = Windows::Media::Core::MediaSource::CreateFromStream(memStream, GuessMimeType(winPath));
						} catch (...) {}
					}
				}
				if (fp) fclose(fp);
			}
		}

		EnterCriticalSection(&self->cs);
		if (!self->closing && self->player != nullptr) {
			if (mediaSrc != nullptr) {
				try {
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
	EnterCriticalSection(&slot->cs);
	if (slot->closing || slot->player == nullptr) {
		LeaveCriticalSection(&slot->cs);
		return false;
	}
	slot->isOpened = false;
	slot->openedPending = false;
	slot->endedPending = false;
	slot->failedPending = false;
	slot->hasNewFrame = false;
	try { slot->player->IsLoopingEnabled = loop; } catch (...) {}
	LeaveCriticalSection(&slot->cs);

	std::weak_ptr<PlayerSlot> weakSlot = slot;
	std::thread([weakSlot, copyBuf = std::move(copyBuf)]() {
		auto self = weakSlot.lock();
		if (!self) return;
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
		if (!self->closing && self->player != nullptr) {
			if (mediaSrc != nullptr) {
				try {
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
		if (!slot->closing && slot->player != nullptr && slot->player->Source != nullptr) {
			try { slot->player->Play(); } catch (...) {}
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
		if (!slot->closing && slot->player != nullptr) {
			try { slot->player->Pause(); } catch (...) {}
		}
		LeaveCriticalSection(&slot->cs);
	')
	public static function pause(id:Int):Void {}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return;
		EnterCriticalSection(&slot->cs);
		if (slot->wantPlay) {
			slot->paused = false;
			if (!slot->closing && slot->player != nullptr && slot->player->Source != nullptr) {
				try { slot->player->Play(); } catch (...) {}
			}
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
		if (!slot->closing && slot->player != nullptr) {
			try {
				slot->player->Pause();
				Windows::Foundation::TimeSpan ts;
				ts.Duration = 0;
				slot->player->PlaybackSession->Position = ts;
			} catch (...) {}
		}
		LeaveCriticalSection(&slot->cs);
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
		bool copied = false;
		EnterCriticalSection(&slot->cs);
		if (!slot->closing && slot->hasNewFrame && !slot->pixelBuf.empty()) {
			size_t needed = slot->pixelBuf.size();
			if ((size_t)outBytes->length >= needed) {
				uint8_t* dst = (uint8_t*)(outBytes->GetBase());
				const uint8_t* src = slot->pixelBuf.data();
				if (swapRB) {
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
		LeaveCriticalSection(&slot->cs);
		return copied;
	')
	public static function copyFrame(id:Int, outBytes:BytesData, swapRB:Bool):Bool
	{
		return false;
	}

	@:functionCode('
		auto slot = hxvlc_uwp_native::FindSlot(id);
		if (!slot) return 0;
		int ms = 0;
		EnterCriticalSection(&slot->cs);
		if (!slot->closing && slot->player != nullptr && slot->isOpened) {
			try {
				ms = (int)(slot->player->PlaybackSession->Position.Duration / 10000LL);
			} catch (...) {}
		}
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
		if (!slot->closing && slot->player != nullptr && slot->isOpened) {
			try {
				Windows::Foundation::TimeSpan ts;
				ts.Duration = (long long)ms * 10000LL;
				slot->player->PlaybackSession->Position = ts;
			} catch (...) {}
		}
		LeaveCriticalSection(&slot->cs);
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
		if (!slot->closing && slot->player != nullptr && slot->isOpened) {
			try { slot->player->PlaybackSession->PlaybackRate = rate; } catch (...) {}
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
		slot->volume = vol;
		if (!slot->closing && slot->player != nullptr) {
			try { slot->player->Volume = vol; } catch (...) {}
		}
		LeaveCriticalSection(&slot->cs);
	')
	public static function setVolume(id:Int, vol:Float):Void {}
}
#end
