/*
 * Copyright (C) 2025 Mobile Porting Team
 *
 * Permission is hereby granted, free of charge, to any person obtaining a
 * copy of this software and associated documentation files (the "Software"),
 * to deal in the Software without restriction, including without limitation
 * the rights to use, copy, modify, merge, publish, distribute, sublicense,
 * and/or sell copies of the Software, and to permit persons to whom the
 * Software is furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
 * FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
 * DEALINGS IN THE SOFTWARE.
 */

package mobile.backend;

#if winrt
@:cppFileCode('
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <Windows.h>
#include <fileapifromapp.h>
#include <objbase.h>
#include <wrl/client.h>
#include <roapi.h>
#include <string>
#include <vector>
#include <deque>
#include <set>
#include <unordered_set>
#include <unordered_map>
#include <functional>
#include <thread>
#include <atomic>
#include <cwctype>
#include <stdint.h>

#ifndef __windowsstoragecom_h__
#define __windowsstoragecom_h__
typedef enum HANDLE_OPTIONS {
	HO_NONE = 0,
	HO_OPEN_REQUIRING_OPLOCK = 0x40000,
	HO_DELETE_ON_CLOSE = 0x4000000,
	HO_SEQUENTIAL_SCAN = 0x8000000,
	HO_RANDOM_ACCESS = 0x10000000,
	HO_NO_BUFFERING = 0x20000000,
	HO_OVERLAPPED = 0x40000000,
	HO_WRITE_THROUGH = 0x80000000
} HANDLE_OPTIONS;
DEFINE_ENUM_FLAG_OPERATORS(HANDLE_OPTIONS);

typedef enum HANDLE_ACCESS_OPTIONS {
	HAO_NONE = 0,
	HAO_READ_ATTRIBUTES = 0x80,
	HAO_READ = 0x120089,
	HAO_WRITE = 0x120116,
	HAO_DELETE = 0x10000
} HANDLE_ACCESS_OPTIONS;
DEFINE_ENUM_FLAG_OPERATORS(HANDLE_ACCESS_OPTIONS);

typedef enum HANDLE_SHARING_OPTIONS {
	HSO_SHARE_NONE = 0,
	HSO_SHARE_READ = 0x1,
	HSO_SHARE_WRITE = 0x2,
	HSO_SHARE_DELETE = 0x4
} HANDLE_SHARING_OPTIONS;
DEFINE_ENUM_FLAG_OPERATORS(HANDLE_SHARING_OPTIONS);

typedef enum HANDLE_CREATION_OPTIONS {
	HCO_CREATE_NEW = 0x1,
	HCO_CREATE_ALWAYS = 0x2,
	HCO_OPEN_EXISTING = 0x3,
	HCO_OPEN_ALWAYS = 0x4,
	HCO_TRUNCATE_EXISTING = 0x5
} HANDLE_CREATION_OPTIONS;

#ifndef __IOplockBreakingHandler_INTERFACE_DEFINED__
#define __IOplockBreakingHandler_INTERFACE_DEFINED__
MIDL_INTERFACE("826ABE3D-3ACD-47D3-84F2-88AAEDCF6304")
IOplockBreakingHandler : public IUnknown {
public:
	virtual HRESULT STDMETHODCALLTYPE OplockBreaking(void) = 0;
};
#endif

#ifndef __IStorageItemHandleAccess_INTERFACE_DEFINED__
#define __IStorageItemHandleAccess_INTERFACE_DEFINED__
MIDL_INTERFACE("5CA296B2-2C25-4D22-B785-B885C8201E6A")
IStorageItemHandleAccess : public IUnknown {
public:
	virtual HRESULT STDMETHODCALLTYPE Create(
		HANDLE_ACCESS_OPTIONS accessOptions,
		HANDLE_SHARING_OPTIONS sharingOptions,
		HANDLE_OPTIONS options,
		IOplockBreakingHandler* oplockBreakingHandler,
		HANDLE* interopHandle) = 0;
};
#endif

#ifndef __IStorageFolderHandleAccess_INTERFACE_DEFINED__
#define __IStorageFolderHandleAccess_INTERFACE_DEFINED__
MIDL_INTERFACE("DF19938F-5462-48A0-BE65-D2A3271A08D6")
IStorageFolderHandleAccess : public IUnknown {
public:
	virtual HRESULT STDMETHODCALLTYPE Create(
		LPCWSTR fileName,
		HANDLE_CREATION_OPTIONS creationOptions,
		HANDLE_ACCESS_OPTIONS accessOptions,
		HANDLE_SHARING_OPTIONS sharingOptions,
		HANDLE_OPTIONS options,
		IOplockBreakingHandler* oplockBreakingHandler,
		HANDLE* interopHandle) = 0;
};
#endif
#endif

extern "C" {
typedef void* (*PsychUwpBrokerOpenHandleFn)(const wchar_t*, unsigned long, unsigned long, unsigned long);
extern PsychUwpBrokerOpenHandleFn g_psych_uwp_broker_open_fn;
}

namespace psych_uwp_usb {

static INIT_ONCE g_usbOnce = INIT_ONCE_STATIC_INIT;
static CRITICAL_SECTION g_usbLock;
static CRITICAL_SECTION g_brokerCacheLock;

static volatile LONG g_syncState = 0; // 0 = idle, 1 = running, 2 = completed
static volatile LONG g_scanActive = 0; // 1 while directory scanner is still discovering files
static volatile LONG g_syncFoundMods = 0;
static volatile LONG g_syncTotalFiles = 0;
static volatile LONG g_syncDoneFiles = 0;

static std::string g_currentModName;
static std::string g_resolvedRoot = "Z:/xbox_usb_not_connected/xbox/";

struct BrokerRefs {
	Windows::Storage::StorageFolder^ srcMods;
	Windows::Storage::StorageFolder^ dstMods;
};

static int g_usbMode = 0; // 0 = none, 1 = win32-cache, 2 = broker-cache, 3 = direct-usb-fromapp
static std::wstring g_usbSrcModsWin32;
static std::wstring g_dstModsWin32;
static std::wstring g_dstModsNormLower;
static BrokerRefs* g_brokerRefs = nullptr;
static Windows::Storage::StorageFolder^ g_brokerUsbXboxFolder = nullptr;
static Windows::Storage::StorageFolder^ g_brokerUsbModsFolder = nullptr;
static std::wstring g_brokerUsbXboxPathLower;
static std::wstring g_brokerUsbModsPathLower;
static std::unordered_map<std::wstring, Windows::Storage::StorageFolder^> g_brokerDirCache;
static std::unordered_set<std::wstring> g_brokerMissingFilesLower;
static std::unordered_set<std::wstring> g_brokerMissingDirsLower;
static CRITICAL_SECTION g_mtaCallLock;
static HANDLE g_mtaReqEvent = nullptr;
static HANDLE g_mtaDoneEvent = nullptr;
static const std::function<void()>* g_mtaPendingTask = nullptr;
static bool g_mtaWorkerStarted = false;
static bool g_hasLooseRootMod = false;
static std::set<std::wstring> g_fullySyncedMods;
static std::set<std::wstring> g_syncedSongs;
static std::set<std::wstring> g_syncedSongAssets;
static std::unordered_set<std::wstring> g_onDemandProbedLower;

// Live streaming RAM index queue populated simultaneously during USB scanning!
static std::unordered_set<std::wstring> g_recordedPathsLower;
static std::unordered_set<std::wstring> g_recordedIndexedDirsLower;
static std::vector<std::string> g_pendingRamEntries;

static volatile LONG g_keepAliveProbeReady = 0; // 0=none, 1=small file, 2=>=4KB file
static volatile LONG g_keepAliveMode = 0; // 0=paused, 1=menu(5s), 2=active(2.5s)
static volatile LONG g_keepAliveShutdown = 0;
static volatile LONG g_keepAlivePulseRequested = 0;
static HANDLE g_keepAliveEvent = nullptr;
static bool g_keepAliveThreadStarted = false;
static alignas(4096) unsigned char g_keepAliveBuf[4096];
static std::wstring g_keepAliveProbeFile;

static HANDLE OpenFindFirstAnyW(const wchar_t* pattern, WIN32_FIND_DATAW* pFd, DWORD flags = FIND_FIRST_EX_LARGE_FETCH)
{
	HANDLE h = FindFirstFileExFromAppW(pattern, FindExInfoBasic, pFd, FindExSearchNameMatch, nullptr, flags);
	if (h == INVALID_HANDLE_VALUE) {
		h = FindFirstFileExW(pattern, FindExInfoBasic, pFd, FindExSearchNameMatch, nullptr, flags);
	}
	return h;
}

static bool GetAttrsAnyW(const wchar_t* path, WIN32_FILE_ATTRIBUTE_DATA* outFad)
{
	if (!path || !*path || !outFad) return false;
	if (GetFileAttributesExFromAppW(path, GetFileExInfoStandard, outFad)) return true;
	return GetFileAttributesExW(path, GetFileExInfoStandard, outFad) != FALSE;
}

static bool CreateDirAnyW(const wchar_t* path)
{
	if (!path || !*path) return false;
	if (CreateDirectoryW(path, nullptr)) return true;
	if (GetLastError() == ERROR_ALREADY_EXISTS) return true;
	if (CreateDirectoryFromAppW(path, nullptr)) return true;
	return GetLastError() == ERROR_ALREADY_EXISTS;
}

static void CopyFileAnyW(const wchar_t* src, const wchar_t* dst)
{
	if (!CopyFileExW(src, dst, nullptr, nullptr, nullptr, 0)) {
		CopyFileFromAppW(src, dst, FALSE);
	}
}

template <typename T>
static T WaitOp(Windows::Foundation::IAsyncOperation<T>^ op, DWORD timeoutMs = 30000)
{
	T res = T();
	if (op == nullptr) return res;
	HANDLE evt = CreateEventExW(nullptr, nullptr, CREATE_EVENT_MANUAL_RESET, EVENT_ALL_ACCESS);
	if (!evt) return res;
	op->Completed = ref new Windows::Foundation::AsyncOperationCompletedHandler<T>(
		[&res, evt](Windows::Foundation::IAsyncOperation<T>^ info, Windows::Foundation::AsyncStatus st) {
			if (st == Windows::Foundation::AsyncStatus::Completed) {
				try { res = info->GetResults(); } catch (...) {}
			}
			SetEvent(evt);
		});
	WaitForSingleObjectEx(evt, timeoutMs, FALSE);
	CloseHandle(evt);
	return res;
}

static std::string WideToUtf8(const std::wstring& w)
{
	if (w.empty()) return std::string();
	int n = WideCharToMultiByte(CP_UTF8, 0, w.c_str(), -1, nullptr, 0, nullptr, nullptr);
	if (n <= 1) return std::string();
	std::string s((size_t)(n - 1), (char)0);
	WideCharToMultiByte(CP_UTF8, 0, w.c_str(), -1, &s[0], n, nullptr, nullptr);
	return s;
}

static std::wstring Utf8ToWide(const char* utf8)
{
	if (!utf8 || !*utf8) return std::wstring();
	int n = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, nullptr, 0);
	if (n <= 1) return std::wstring();
	std::wstring w((size_t)(n - 1), (wchar_t)0);
	MultiByteToWideChar(CP_UTF8, 0, utf8, -1, &w[0], n);
	return w;
}

static std::wstring NormalizeSlashWide(const std::wstring& w)
{
	std::wstring out = w;
	for (auto& c : out) { if (c == (wchar_t)92) c = (wchar_t)47; }
	while (out.size() > 3 && out.back() == (wchar_t)47) out.pop_back();
	return out;
}

static std::string WideToUtf8SlashDir(const std::wstring& w)
{
	std::string s = WideToUtf8(w);
	for (auto& ch : s) { if (ch == (char)92) ch = (char)47; }
	if (!s.empty() && s.back() != (char)47) s.push_back((char)47);
	return s;
}

static std::wstring ToLowerWide(const std::wstring& s)
{
	std::wstring out = s;
	for (auto& c : out) {
		if (c >= (wchar_t)65 && c <= (wchar_t)90) c = (wchar_t)(c - (wchar_t)65 + (wchar_t)97);
		else c = (wchar_t)std::towlower(c);
	}
	return out;
}

static std::wstring NormalizeSongKey(const std::wstring& s)
{
	std::wstring out;
	out.reserve(s.size());
	for (wchar_t ch : s) {
		wchar_t c = (ch >= (wchar_t)65 && ch <= (wchar_t)90) ? (wchar_t)(ch - (wchar_t)65 + (wchar_t)97) : (wchar_t)std::towlower(ch);
		if (c == (wchar_t)32 || c == (wchar_t)45 || c == (wchar_t)95 || c == (wchar_t)39 ||
			c == (wchar_t)46 || c == (wchar_t)44 || c == (wchar_t)33 || c == (wchar_t)63 ||
			c == (wchar_t)37 || c == (wchar_t)34) {
			continue;
		}
		out.push_back(c);
	}
	return out;
}

static std::vector<std::wstring> SplitLinesWide(const char* utf8List)
{
	std::vector<std::wstring> out;
	std::wstring all = Utf8ToWide(utf8List);
	size_t start = 0;
	while (start <= all.size()) {
		size_t nl = all.find((wchar_t)10, start);
		std::wstring item = (nl == std::wstring::npos) ? all.substr(start) : all.substr(start, nl - start);
		while (!item.empty() && (item.back() == (wchar_t)13 || item.back() == (wchar_t)32)) item.pop_back();
		size_t lead = 0;
		while (lead < item.size() && item[lead] == (wchar_t)32) lead++;
		if (lead > 0) item.erase(0, lead);
		if (!item.empty()) out.push_back(item);
		if (nl == std::wstring::npos) break;
		start = nl + 1;
	}
	return out;
}

static bool EndsWithLower(const std::wstring& lowerStr, const wchar_t* suffix)
{
	size_t slen = wcslen(suffix);
	if (lowerStr.size() < slen) return false;
	return lowerStr.compare(lowerStr.size() - slen, slen, suffix) == 0;
}

static bool IsReservedModSubfolder(const std::wstring& lowerName)
{
	return lowerName == L"characters" ||
		lowerName == L"custom_events" ||
		lowerName == L"custom_notetypes" ||
		lowerName == L"data" ||
		lowerName == L"songs" ||
		lowerName == L"music" ||
		lowerName == L"sounds" ||
		lowerName == L"shaders" ||
		lowerName == L"videos" ||
		lowerName == L"images" ||
		lowerName == L"stages" ||
		lowerName == L"weeks" ||
		lowerName == L"fonts" ||
		lowerName == L"scripts" ||
		lowerName == L"achievements";
}

static bool IsStage1MenuImageFolder(const std::wstring& lowerName)
{
	return lowerName == L"icons" ||
		lowerName == L"storymenu" ||
		lowerName == L"menudifficulties" ||
		lowerName == L"menucharacters" ||
		lowerName == L"menubackgrounds";
}

static bool IsStage1RootFile(const std::wstring& lowerName)
{
	return lowerName == L"pack.json" ||
		lowerName == L"pack.png" ||
		lowerName == L"pack-pixel.png" ||
		EndsWithLower(lowerName, L".json") ||
		EndsWithLower(lowerName, L".txt");
}

static bool IsStage1TextOrScriptFile(const std::wstring& lowerName)
{
	return EndsWithLower(lowerName, L".json") ||
		EndsWithLower(lowerName, L".txt") ||
		EndsWithLower(lowerName, L".lua") ||
		EndsWithLower(lowerName, L".hx") ||
		EndsWithLower(lowerName, L".xml");
}

static std::wstring StripExtensionLower(const std::wstring& lowerFileName)
{
	size_t dot = lowerFileName.find_last_of((wchar_t)46);
	if (dot == std::wstring::npos || dot == 0) return lowerFileName;
	return lowerFileName.substr(0, dot);
}

static bool IsHeavyMediaFile(const std::wstring& lowerName)
{
	return EndsWithLower(lowerName, L".ogg") ||
		EndsWithLower(lowerName, L".mp4") ||
		EndsWithLower(lowerName, L".mov") ||
		EndsWithLower(lowerName, L".mkv") ||
		EndsWithLower(lowerName, L".webm") ||
		EndsWithLower(lowerName, L".avi") ||
		EndsWithLower(lowerName, L".wav");
}

static bool IsDotEntry(const wchar_t* name)
{
	if (!name) return true;
	if (name[0] == (wchar_t)46 && name[1] == 0) return true;
	if (name[0] == (wchar_t)46 && name[1] == (wchar_t)46 && name[2] == 0) return true;
	return false;
}

static bool LocalFileAlreadyCached(const std::wstring& localPath)
{
	if (localPath.empty()) return false;
	WIN32_FILE_ATTRIBUTE_DATA fad = {};
	return GetAttrsAnyW(localPath.c_str(), &fad) && ((fad.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0);
}

// ============================================================================
// LIVE RAM INDEX STREAMING (Populated simultaneously during scan!)
// ============================================================================

static void RecordDiscoveredPathInternalLocked(bool isDir, const std::wstring& normSlashPath)
{
	if (normSlashPath.empty()) return;
	std::wstring lower = ToLowerWide(normSlashPath);

	// Ensure parent directories up to g_dstModsNormLower are emitted first!
	if (!g_dstModsNormLower.empty() && lower.size() > g_dstModsNormLower.size()) {
		size_t slashPos = normSlashPath.find_last_of((wchar_t)47);
		if (slashPos != std::wstring::npos && slashPos >= g_dstModsNormLower.size()) {
			std::wstring parentSlash = normSlashPath.substr(0, slashPos);
			std::wstring parentLower = ToLowerWide(parentSlash);
			if (g_recordedPathsLower.find(parentLower) == g_recordedPathsLower.end()) {
				RecordDiscoveredPathInternalLocked(true, parentSlash);
			}
		}
	}

	if (g_recordedPathsLower.insert(lower).second) {
		std::string prefix = isDir ? "D|" : "F|";
		g_pendingRamEntries.push_back(prefix + WideToUtf8(normSlashPath));
	}
}

static void RecordIndexedDirInternalLocked(const std::wstring& normSlashDir)
{
	if (normSlashDir.empty()) return;
	RecordDiscoveredPathInternalLocked(true, normSlashDir);
	std::wstring lower = ToLowerWide(normSlashDir);
	if (g_recordedIndexedDirsLower.insert(lower).second) {
		g_pendingRamEntries.push_back(std::string("I|") + WideToUtf8(normSlashDir));
	}
}

static void RecordDiscoveredPath(bool isDir, const std::wstring& rawDstPath)
{
	if (rawDstPath.empty()) return;
	std::wstring normSlash = NormalizeSlashWide(rawDstPath);
	EnterCriticalSection(&g_usbLock);
	RecordDiscoveredPathInternalLocked(isDir, normSlash);
	LeaveCriticalSection(&g_usbLock);
}

static void PublishActiveCacheDirs(const std::wstring& dstXboxDir, const std::wstring& dstModsDir)
{
	std::string slashRoot = WideToUtf8SlashDir(dstXboxDir);
	std::wstring normMods = NormalizeSlashWide(dstModsDir);
	EnterCriticalSection(&g_usbLock);
	g_resolvedRoot = slashRoot;
	g_dstModsWin32 = dstModsDir;
	g_dstModsNormLower = ToLowerWide(normMods);
	RecordDiscoveredPathInternalLocked(true, normMods);
	LeaveCriticalSection(&g_usbLock);
}

static std::string PopPendingRamEntriesJoined()
{
	EnterCriticalSection(&g_usbLock);
	if (g_pendingRamEntries.empty()) {
		LeaveCriticalSection(&g_usbLock);
		return std::string();
	}
	std::vector<std::string> batch;
	batch.swap(g_pendingRamEntries);
	LeaveCriticalSection(&g_usbLock);

	size_t totalBytes = 0;
	for (const auto& s : batch) totalBytes += s.size() + 1;
	std::string out;
	out.reserve(totalBytes);
	for (size_t i = 0; i < batch.size(); ++i) {
		if (i > 0) out.push_back((char)10);
		out.append(batch[i]);
	}
	return out;
}

static std::string ListBrokerDirEntriesFallback(const std::wstring& dirWin32, bool typed);

static std::string SafeReadDirWin32Joined(const char* utf8Dir)
{
	std::wstring dir = Utf8ToWide(utf8Dir);
	if (dir.empty()) return std::string();
	for (auto& c : dir) { if (c == (wchar_t)47) c = (wchar_t)92; }
	while (dir.size() > 3 && dir.back() == (wchar_t)92) dir.pop_back();

	std::wstring sep(1, (wchar_t)92);
	std::wstring pattern = dir + sep + (wchar_t)42;
	WIN32_FIND_DATAW fd = {};
	HANDLE h = OpenFindFirstAnyW(pattern.c_str(), &fd, FIND_FIRST_EX_LARGE_FETCH);
	if (h == INVALID_HANDLE_VALUE) {
		DWORD lastErr = GetLastError();
		if (lastErr == ERROR_ACCESS_DENIED) {
			return ListBrokerDirEntriesFallback(dir, false);
		}
		return std::string();
	}

	std::string out;
	do {
		if (IsDotEntry(fd.cFileName)) continue;
		std::string name = WideToUtf8(fd.cFileName);
		if (!name.empty()) {
			if (!out.empty()) out.push_back((char)10);
			out.append(name);
		}
	} while (FindNextFileW(h, &fd));
	FindClose(h);
	return out;
}

static std::string ListDirTypedFromAppJoined(const char* utf8Dir)
{
	std::wstring dir = Utf8ToWide(utf8Dir);
	if (dir.empty()) return std::string();
	for (auto& c : dir) { if (c == (wchar_t)47) c = (wchar_t)92; }
	while (dir.size() > 3 && dir.back() == (wchar_t)92) dir.pop_back();

	std::wstring sep(1, (wchar_t)92);
	std::wstring pattern = dir + sep + (wchar_t)42;
	WIN32_FIND_DATAW fd = {};
	HANDLE h = OpenFindFirstAnyW(pattern.c_str(), &fd, FIND_FIRST_EX_LARGE_FETCH);
	if (h == INVALID_HANDLE_VALUE) {
		DWORD lastErr = GetLastError();
		if (lastErr == ERROR_ACCESS_DENIED) {
			return ListBrokerDirEntriesFallback(dir, true);
		}
		return std::string();
	}

	std::string out;
	out.reserve(512);
	do {
		if (IsDotEntry(fd.cFileName)) continue;
		std::string name = WideToUtf8(fd.cFileName);
		if (!name.empty()) {
			if (!out.empty()) out.push_back((char)10);
			const bool isDir = (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
			out.append(isDir ? "D|" : "F|");
			out.append(name);
		}
	} while (FindNextFileW(h, &fd));
	FindClose(h);
	return out;
}

static void Win32DeleteTreeFast(const std::wstring& dirPath, int depth = 0)
{
	if (dirPath.empty() || depth > 24) return;
	std::wstring sep(1, (wchar_t)92);
	std::wstring pattern = dirPath + sep + (wchar_t)42;
	WIN32_FIND_DATAW fd = {};
	HANDLE h = FindFirstFileExW(pattern.c_str(), FindExInfoBasic, &fd, FindExSearchNameMatch, nullptr, 0);
	if (h == INVALID_HANDLE_VALUE) return;
	do {
		if (IsDotEntry(fd.cFileName)) continue;
		std::wstring child = dirPath + sep + fd.cFileName;
		if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
			Win32DeleteTreeFast(child, depth + 1);
			SetFileAttributesW(child.c_str(), FILE_ATTRIBUTE_NORMAL);
			RemoveDirectoryW(child.c_str());
		} else {
			if (fd.dwFileAttributes & FILE_ATTRIBUTE_READONLY) {
				SetFileAttributesW(child.c_str(), FILE_ATTRIBUTE_NORMAL);
			}
			DeleteFileW(child.c_str());
		}
	} while (FindNextFileW(h, &fd));
	FindClose(h);
	SetFileAttributesW(dirPath.c_str(), FILE_ATTRIBUTE_NORMAL);
	RemoveDirectoryW(dirPath.c_str());
}

static void ClearUsbCacheInternal()
{
	try {
		auto cacheRoot = Windows::Storage::ApplicationData::Current->LocalCacheFolder;
		if (cacheRoot != nullptr && cacheRoot->Path != nullptr) {
			std::wstring sep(1, (wchar_t)92);
			std::wstring usbModsPath = std::wstring(cacheRoot->Path->Data()) + sep + L"usb_mods";
			Win32DeleteTreeFast(usbModsPath, 0);
		}
	} catch (...) {}
}

static void ResetUsbSessionTrackingLocked()
{
	g_usbMode = 0;
	g_usbSrcModsWin32.clear();
	g_dstModsWin32.clear();
	g_dstModsNormLower.clear();
	if (g_brokerRefs != nullptr) {
		delete g_brokerRefs;
		g_brokerRefs = nullptr;
	}
	EnterCriticalSection(&g_brokerCacheLock);
	g_brokerUsbXboxFolder = nullptr;
	g_brokerUsbModsFolder = nullptr;
	g_brokerUsbXboxPathLower.clear();
	g_brokerUsbModsPathLower.clear();
	g_brokerDirCache.clear();
	g_brokerMissingFilesLower.clear();
	g_brokerMissingDirsLower.clear();
	LeaveCriticalSection(&g_brokerCacheLock);
	g_hasLooseRootMod = false;
	g_fullySyncedMods.clear();
	g_syncedSongs.clear();
	g_syncedSongAssets.clear();
	g_onDemandProbedLower.clear();
	g_recordedPathsLower.clear();
	g_recordedIndexedDirsLower.clear();
	g_pendingRamEntries.clear();
	g_keepAliveProbeFile.clear();
	InterlockedExchange(&g_keepAliveProbeReady, 0);
}

static void ExecuteUsbKeepAlivePulse()
{
	int mode = 0;
	std::wstring probeFile;
	std::wstring usbModsRoot;
	EnterCriticalSection(&g_usbLock);
	mode = g_usbMode;
	probeFile = g_keepAliveProbeFile;
	usbModsRoot = g_usbSrcModsWin32;
	LeaveCriticalSection(&g_usbLock);

	if (mode != 3 || usbModsRoot.empty()) return;

	if (!probeFile.empty()) {
		CREATEFILE2_EXTENDED_PARAMETERS ext = {};
		ext.dwSize = sizeof(ext);
		ext.dwFileAttributes = FILE_ATTRIBUTE_NORMAL;
		ext.dwFileFlags = FILE_FLAG_NO_BUFFERING;
		HANDLE h = CreateFile2FromAppW(
			probeFile.c_str(),
			GENERIC_READ,
			FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
			OPEN_EXISTING,
			&ext);
		if (h != INVALID_HANDLE_VALUE) {
			DWORD bytesRead = 0;
			BOOL ok = ReadFile(h, g_keepAliveBuf, 4096u, &bytesRead, nullptr);
			CloseHandle(h);
			if (ok) return;
		}
		EnterCriticalSection(&g_usbLock);
		if (g_keepAliveProbeFile == probeFile) {
			g_keepAliveProbeFile.clear();
			InterlockedExchange(&g_keepAliveProbeReady, 0);
		}
		LeaveCriticalSection(&g_usbLock);
	}

	std::wstring sep(1, (wchar_t)92);
	std::wstring pattern = usbModsRoot + sep + (wchar_t)42;
	WIN32_FIND_DATAW fd = {};
	HANDLE hFind = FindFirstFileExFromAppW(pattern.c_str(), FindExInfoBasic, &fd, FindExSearchNameMatch, nullptr, FIND_FIRST_EX_LARGE_FETCH);
	if (hFind != INVALID_HANDLE_VALUE) {
		do {
			if (IsDotEntry(fd.cFileName)) continue;
			if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
				std::wstring candidate = usbModsRoot + sep + fd.cFileName;
				const bool isBig = (fd.nFileSizeHigh > 0 || fd.nFileSizeLow >= 4096u);
				EnterCriticalSection(&g_usbLock);
				if (g_keepAliveProbeFile.empty() || isBig) {
					g_keepAliveProbeFile = candidate;
					InterlockedExchange(&g_keepAliveProbeReady, isBig ? 2 : 1);
				}
				LeaveCriticalSection(&g_usbLock);
				if (isBig) break;
			}
		} while (FindNextFileW(hFind, &fd));
		FindClose(hFind);
	}
}

static void EnsureKeepAliveThreadStarted()
{
	if (g_keepAliveThreadStarted) return;
	if (!g_keepAliveEvent) {
		g_keepAliveEvent = CreateEventExW(nullptr, nullptr, 0, EVENT_ALL_ACCESS);
	}
	g_keepAliveThreadStarted = true;
	std::thread([]() {
		SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_BELOW_NORMAL);
		while (InterlockedCompareExchange(&g_keepAliveShutdown, 0, 0) == 0) {
			LONG mode = InterlockedCompareExchange(&g_keepAliveMode, 0, 0);
			DWORD waitMs = (mode >= 2) ? 2500u : ((mode == 1) ? 5000u : INFINITE);
			DWORD wr = WAIT_TIMEOUT;
			if (g_keepAliveEvent != nullptr) {
				wr = WaitForSingleObjectEx(g_keepAliveEvent, waitMs, FALSE);
			} else {
				break;
			}
			if (InterlockedCompareExchange(&g_keepAliveShutdown, 0, 0) != 0) break;
			mode = InterlockedCompareExchange(&g_keepAliveMode, 0, 0);
			LONG forced = InterlockedExchange(&g_keepAlivePulseRequested, 0);
			if (mode > 0 && (wr == WAIT_TIMEOUT || forced != 0)) {
				ExecuteUsbKeepAlivePulse();
			}
		}
	}).detach();
}

static void EnsureUsbInit();
static bool IsDirectUsbMode();

static void SetUsbKeepAliveMode(int mode)
{
	EnsureUsbInit();
	if (mode > 0) EnsureKeepAliveThreadStarted();
	InterlockedExchange(&g_keepAliveMode, (LONG)mode);
	if (mode >= 2) {
		InterlockedExchange(&g_keepAlivePulseRequested, 1);
	}
	if (g_keepAliveEvent != nullptr) {
		SetEvent(g_keepAliveEvent);
	}
}

static void TriggerUsbKeepAlivePulse()
{
	EnsureUsbInit();
	if (InterlockedCompareExchange(&g_keepAliveMode, 0, 0) > 0 && g_keepAliveEvent != nullptr) {
		InterlockedExchange(&g_keepAlivePulseRequested, 1);
		SetEvent(g_keepAliveEvent);
	}
}

static void* OpenUsbHandleViaBrokerFallback(const wchar_t* wpath, unsigned long access, unsigned long share, unsigned long disp);

static BOOL CALLBACK InitUsbGlobals(PINIT_ONCE, PVOID, PVOID*)
{
	InitializeCriticalSection(&g_usbLock);
	InitializeCriticalSection(&g_brokerCacheLock);
	InitializeCriticalSection(&g_mtaCallLock);
	g_psych_uwp_broker_open_fn = &OpenUsbHandleViaBrokerFallback;
	try {
		Windows::ApplicationModel::Core::CoreApplication::Exiting +=
			ref new Windows::Foundation::EventHandler<Platform::Object^>(
				[](Platform::Object^, Platform::Object^) {
					InterlockedExchange(&g_keepAliveMode, 0);
					InterlockedExchange(&g_keepAliveShutdown, 1);
					if (g_keepAliveEvent != nullptr) SetEvent(g_keepAliveEvent);
					if (g_usbMode == 1 || g_usbMode == 2) {
						ClearUsbCacheInternal();
					}
				});
		Windows::ApplicationModel::Core::CoreApplication::Suspending +=
			ref new Windows::Foundation::EventHandler<Windows::ApplicationModel::SuspendingEventArgs^>(
				[](Platform::Object^, Windows::ApplicationModel::SuspendingEventArgs^) {
					InterlockedExchange(&g_keepAliveMode, 0);
					if (g_keepAliveEvent != nullptr) SetEvent(g_keepAliveEvent);
				});
		Windows::ApplicationModel::Core::CoreApplication::Resuming +=
			ref new Windows::Foundation::EventHandler<Platform::Object^>(
				[](Platform::Object^, Platform::Object^) {
					if (IsDirectUsbMode()) {
						SetUsbKeepAliveMode(1);
						TriggerUsbKeepAlivePulse();
					}
				});
	} catch (...) {}
	return TRUE;
}

static void EnsureUsbInit()
{
	InitOnceExecuteOnce(&g_usbOnce, InitUsbGlobals, nullptr, nullptr);
}

static void ClearUsbCacheOnExit()
{
	EnsureUsbInit();
	InterlockedExchange(&g_keepAliveMode, 0);
	if (g_keepAliveEvent != nullptr) SetEvent(g_keepAliveEvent);
	int prevMode = 0;
	EnterCriticalSection(&g_usbLock);
	prevMode = g_usbMode;
	ResetUsbSessionTrackingLocked();
	g_resolvedRoot = "Z:/xbox_usb_not_connected/xbox/";
	LeaveCriticalSection(&g_usbLock);

	if (prevMode == 1 || prevMode == 2) {
		std::thread([]() {
			ClearUsbCacheInternal();
		}).join();
	}
}

static void SetCurrentModLabel(const std::string& label)
{
	EnterCriticalSection(&g_usbLock);
	g_currentModName = label;
	LeaveCriticalSection(&g_usbLock);
}

// ============================================================================
// CONCURRENT PRODUCER-CONSUMER STREAMING PIPELINES (Copy WHILE Scanning!)
// ============================================================================

struct Win32CopyJob {
	std::wstring srcFile;
	std::wstring dstFile;
	std::string modName;
};

struct BrokerCopyJob {
	Windows::Storage::StorageFile^ srcFile;
	Windows::Storage::StorageFolder^ dstFolder;
	std::string modName;
};

using AddWin32JobFn = std::function<void(const std::wstring&, const std::wstring&, const std::string&)>;
using AddBrokerJobFn = std::function<void(Windows::Storage::StorageFile^, Windows::Storage::StorageFolder^, const std::string&)>;

static void RunWin32StreamingPipeline(const std::function<void(const AddWin32JobFn&)>& scannerFn)
{
	CRITICAL_SECTION qCs;
	CONDITION_VARIABLE qCv;
	InitializeCriticalSection(&qCs);
	InitializeConditionVariable(&qCv);

	std::deque<Win32CopyJob> queue;
	bool scanDone = false;

	const unsigned int kWorkers = 8u;
	std::vector<std::thread> workers;
	workers.reserve(kWorkers);
	for (unsigned int w = 0; w < kWorkers; ++w) {
		workers.emplace_back([&]() {
			for (;;) {
				Win32CopyJob job;
				EnterCriticalSection(&qCs);
				while (queue.empty() && !scanDone) {
					SleepConditionVariableCS(&qCv, &qCs, INFINITE);
				}
				if (queue.empty() && scanDone) {
					LeaveCriticalSection(&qCs);
					break;
				}
				job = std::move(queue.front());
				queue.pop_front();
				LeaveCriticalSection(&qCs);

				CopyFileAnyW(job.srcFile.c_str(), job.dstFile.c_str());
				SetFileAttributesW(job.dstFile.c_str(), FILE_ATTRIBUTE_NORMAL);
				InterlockedIncrement(&g_syncDoneFiles);
			}
		});
	}

	AddWin32JobFn enqueueFile = [&](const std::wstring& srcFile, const std::wstring& dstFile, const std::string& modLabel) {
		RecordDiscoveredPath(false, dstFile);
		if (LocalFileAlreadyCached(dstFile)) {
			return;
		}
		InterlockedIncrement(&g_syncTotalFiles);
		EnterCriticalSection(&qCs);
		queue.push_back({ srcFile, dstFile, modLabel });
		LeaveCriticalSection(&qCs);
		WakeConditionVariable(&qCv);
	};

	InterlockedExchange(&g_scanActive, 1);
	try {
		scannerFn(enqueueFile);
	} catch (...) {}
	InterlockedExchange(&g_scanActive, 0);

	EnterCriticalSection(&qCs);
	scanDone = true;
	LeaveCriticalSection(&qCs);
	WakeAllConditionVariable(&qCv);

	for (auto& th : workers) th.join();
	DeleteCriticalSection(&qCs);
}

static void RunBrokerStreamingPipeline(const std::function<void(const AddBrokerJobFn&)>& scannerFn)
{
	CRITICAL_SECTION qCs;
	InitializeCriticalSection(&qCs);
	HANDLE wakeEvt = CreateEventExW(nullptr, nullptr, 0, EVENT_ALL_ACCESS); // auto-reset

	std::deque<BrokerCopyJob> queue;
	bool scanDone = false;

	std::thread consumer([&]() {
		const size_t kSlots = 16;
		HANDLE slotEvents[kSlots] = {};
		bool slotBusy[kSlots] = {};
		size_t activeCount = 0;

		for (size_t s = 0; s < kSlots; ++s) {
			slotEvents[s] = CreateEventExW(nullptr, nullptr, CREATE_EVENT_MANUAL_RESET, EVENT_ALL_ACCESS);
		}

		for (;;) {
			// Fill any free async copy slots immediately from the streaming queue
			for (size_t s = 0; s < kSlots; ++s) {
				if (slotBusy[s]) continue;
				BrokerCopyJob job;
				bool gotJob = false;
				EnterCriticalSection(&qCs);
				if (!queue.empty()) {
					job = std::move(queue.front());
					queue.pop_front();
					gotJob = true;
				}
				LeaveCriticalSection(&qCs);
				if (!gotJob) break;

				ResetEvent(slotEvents[s]);
				try {
					auto op = job.srcFile->CopyAsync(
						job.dstFolder,
						job.srcFile->Name,
						Windows::Storage::NameCollisionOption::ReplaceExisting
					);
					HANDLE hEvt = slotEvents[s];
					op->Completed = ref new Windows::Foundation::AsyncOperationCompletedHandler<Windows::Storage::StorageFile^>(
						[hEvt](Windows::Foundation::IAsyncOperation<Windows::Storage::StorageFile^>^, Windows::Foundation::AsyncStatus) {
							SetEvent(hEvt);
						});
					slotBusy[s] = true;
					activeCount++;
				} catch (...) {
					InterlockedIncrement(&g_syncDoneFiles);
				}
			}

			bool doneAll = false;
			EnterCriticalSection(&qCs);
			doneAll = (activeCount == 0 && queue.empty() && scanDone);
			LeaveCriticalSection(&qCs);
			if (doneAll) break;

			HANDLE waitHandles[kSlots + 1];
			size_t waitSlotMap[kSlots + 1];
			DWORD waitCount = 0;
			if (wakeEvt) {
				waitHandles[waitCount] = wakeEvt;
				waitSlotMap[waitCount] = (size_t)-1;
				waitCount++;
			}
			for (size_t s = 0; s < kSlots; ++s) {
				if (slotBusy[s]) {
					waitHandles[waitCount] = slotEvents[s];
					waitSlotMap[waitCount] = s;
					waitCount++;
				}
			}
			if (waitCount == 0) break;

			DWORD wr = WaitForMultipleObjectsEx(waitCount, waitHandles, FALSE, 60000, FALSE);
			if (wr >= WAIT_OBJECT_0 && wr < WAIT_OBJECT_0 + waitCount) {
				for (DWORD w = 0; w < waitCount; ++w) {
					size_t slotIdx = waitSlotMap[w];
					if (slotIdx == (size_t)-1) continue;
					if (WaitForSingleObjectEx(waitHandles[w], 0, FALSE) == WAIT_OBJECT_0) {
						slotBusy[slotIdx] = false;
						activeCount--;
						InterlockedIncrement(&g_syncDoneFiles);
					}
				}
			} else {
				for (size_t s = 0; s < kSlots; ++s) {
					if (slotBusy[s]) {
						slotBusy[s] = false;
						InterlockedIncrement(&g_syncDoneFiles);
					}
				}
				activeCount = 0;
			}
		}

		for (size_t s = 0; s < kSlots; ++s) {
			if (slotEvents[s]) CloseHandle(slotEvents[s]);
		}
	});

	AddBrokerJobFn enqueueBrokerFile = [&](Windows::Storage::StorageFile^ srcFile, Windows::Storage::StorageFolder^ dstFolder, const std::string& modLabel) {
		if (srcFile == nullptr || dstFolder == nullptr || srcFile->Name == nullptr) return;
		std::wstring dstFileWin;
		if (dstFolder->Path != nullptr && dstFolder->Path->Length() > 0) {
			std::wstring sep(1, (wchar_t)92);
			dstFileWin = std::wstring(dstFolder->Path->Data()) + sep + srcFile->Name->Data();
			RecordDiscoveredPath(false, dstFileWin);
			if (LocalFileAlreadyCached(dstFileWin)) {
				return;
			}
		}
		InterlockedIncrement(&g_syncTotalFiles);
		EnterCriticalSection(&qCs);
		queue.push_back({ srcFile, dstFolder, modLabel });
		LeaveCriticalSection(&qCs);
		if (wakeEvt) SetEvent(wakeEvt);
	};

	InterlockedExchange(&g_scanActive, 1);
	try {
		scannerFn(enqueueBrokerFile);
	} catch (...) {}
	InterlockedExchange(&g_scanActive, 0);

	EnterCriticalSection(&qCs);
	scanDone = true;
	LeaveCriticalSection(&qCs);
	if (wakeEvt) SetEvent(wakeEvt);

	consumer.join();
	if (wakeEvt) CloseHandle(wakeEvt);
	DeleteCriticalSection(&qCs);
}

// ============================================================================
// PATH HELPERS
// ============================================================================

static bool HasAnySubdirWin32(const std::wstring& dirPath)
{
	std::wstring sep(1, (wchar_t)92);
	std::wstring pattern = dirPath + sep + (wchar_t)42;
	WIN32_FIND_DATAW fd = {};
	HANDLE h = OpenFindFirstAnyW(pattern.c_str(), &fd, 0);
	if (h == INVALID_HANDLE_VALUE) return false;
	bool found = false;
	do {
		if (IsDotEntry(fd.cFileName)) continue;
		found = true;
		break;
	} while (FindNextFileW(h, &fd));
	FindClose(h);
	return found;
}

static std::wstring FindChildDirWin32(const std::wstring& parentDir, const std::wstring& targetName)
{
	if (parentDir.empty() || targetName.empty()) return std::wstring();
	std::wstring sep(1, (wchar_t)92);
	std::wstring direct = parentDir + sep + targetName;
	WIN32_FILE_ATTRIBUTE_DATA fad = {};
	if (GetAttrsAnyW(direct.c_str(), &fad) && (fad.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) {
		return direct;
	}

	std::wstring targetLower = ToLowerWide(targetName);
	std::wstring pattern = parentDir + sep + (wchar_t)42;
	WIN32_FIND_DATAW fd = {};
	HANDLE h = OpenFindFirstAnyW(pattern.c_str(), &fd, 0);
	if (h == INVALID_HANDLE_VALUE) return std::wstring();
	std::wstring matched;
	do {
		if (IsDotEntry(fd.cFileName)) continue;
		if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) continue;
		if (ToLowerWide(fd.cFileName) == targetLower) {
			matched = parentDir + sep + fd.cFileName;
			break;
		}
	} while (FindNextFileW(h, &fd));
	FindClose(h);
	return matched;
}

static bool MatchesAnySongTarget(const std::wstring& folderName, const std::vector<std::wstring>& targetSongs)
{
	if (folderName.empty() || targetSongs.empty()) return false;
	std::wstring fl = ToLowerWide(folderName);
	std::wstring fn = NormalizeSongKey(folderName);
	for (const auto& t : targetSongs) {
		if (fl == ToLowerWide(t)) return true;
		std::wstring tn = NormalizeSongKey(t);
		if (!tn.empty() && fn == tn) return true;
	}
	return false;
}

static bool HasCachedSongSkeletonDir(const std::wstring& modDstDir, const std::wstring& songTarget)
{
	if (modDstDir.empty() || songTarget.empty()) return false;
	std::wstring sep(1, (wchar_t)92);
	std::wstring songsDir = modDstDir + sep + L"songs";
	WIN32_FILE_ATTRIBUTE_DATA fad = {};
	if (!GetAttrsAnyW(songsDir.c_str(), &fad) || (fad.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) return false;

	std::vector<std::wstring> oneSong = { songTarget };
	std::wstring pattern = songsDir + sep + (wchar_t)42;
	WIN32_FIND_DATAW fd = {};
	HANDLE h = OpenFindFirstAnyW(pattern.c_str(), &fd, 0);
	if (h == INVALID_HANDLE_VALUE) return false;
	bool found = false;
	do {
		if (IsDotEntry(fd.cFileName)) continue;
		if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) continue;
		if (MatchesAnySongTarget(fd.cFileName, oneSong)) {
			found = true;
			break;
		}
	} while (FindNextFileW(h, &fd));
	FindClose(h);
	return found;
}

// ============================================================================
// STAGE 1 (WIN32): Streaming Scan+Cache of weeks, data, songs skeleton, icons
// ============================================================================

static void StreamWin32TreeFiltered(
	const std::wstring& srcDir,
	const std::wstring& dstDir,
	const std::string& modLabel,
	bool skipHeavyMedia,
	bool jsonTxtOnly,
	int depth,
	const AddWin32JobFn& enqueue)
{
	if (depth > 16) return;
	CreateDirAnyW(dstDir.c_str());
	RecordDiscoveredPath(true, dstDir);

	std::wstring sep(1, (wchar_t)92);
	std::wstring pattern = srcDir + sep + (wchar_t)42;
	WIN32_FIND_DATAW fd = {};
	HANDLE h = OpenFindFirstAnyW(pattern.c_str(), &fd, FIND_FIRST_EX_LARGE_FETCH);
	if (h == INVALID_HANDLE_VALUE) return;

	do {
		if (IsDotEntry(fd.cFileName)) continue;
		if (fd.dwFileAttributes & FILE_ATTRIBUTE_HIDDEN) continue;
		std::wstring childSrc = srcDir + sep + fd.cFileName;
		std::wstring childDst = dstDir + sep + fd.cFileName;

		if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
			StreamWin32TreeFiltered(childSrc, childDst, modLabel, skipHeavyMedia, jsonTxtOnly, depth + 1, enqueue);
		} else {
			std::wstring lower = ToLowerWide(fd.cFileName);
			if (jsonTxtOnly && !IsStage1TextOrScriptFile(lower)) continue;
			if (skipHeavyMedia && IsHeavyMediaFile(lower)) continue;
			enqueue(childSrc, childDst, modLabel);
		}
	} while (FindNextFileW(h, &fd));
	FindClose(h);
}

static void StreamWin32SongsSkeletonOnly(const std::wstring& srcSongsDir, const std::wstring& dstSongsDir)
{
	CreateDirAnyW(dstSongsDir.c_str());
	RecordDiscoveredPath(true, dstSongsDir);
	std::wstring sep(1, (wchar_t)92);
	std::wstring pattern = srcSongsDir + sep + (wchar_t)42;
	WIN32_FIND_DATAW fd = {};
	HANDLE h = OpenFindFirstAnyW(pattern.c_str(), &fd, FIND_FIRST_EX_LARGE_FETCH);
	if (h == INVALID_HANDLE_VALUE) return;
	do {
		if (IsDotEntry(fd.cFileName)) continue;
		if (fd.dwFileAttributes & FILE_ATTRIBUTE_HIDDEN) continue;
		if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
			std::wstring dstSub = dstSongsDir + sep + fd.cFileName;
			CreateDirAnyW(dstSub.c_str());
			RecordDiscoveredPath(true, dstSub);
		}
	} while (FindNextFileW(h, &fd));
	FindClose(h);
}

static void StreamStage1SubfolderWin32(
	const std::wstring& subLower,
	const std::wstring& subSrc,
	const std::wstring& subDst,
	const std::string& modLabel,
	const AddWin32JobFn& enqueue)
{
	if (subLower == L"weeks" || subLower == L"data" || subLower == L"scripts" ||
		subLower == L"custom_events" || subLower == L"custom_notetypes" ||
		subLower == L"shaders" || subLower == L"fonts") {
		StreamWin32TreeFiltered(subSrc, subDst, modLabel, true, false, 0, enqueue);
	} else if (subLower == L"songs") {
		StreamWin32SongsSkeletonOnly(subSrc, subDst);
	} else if (subLower == L"stages" || subLower == L"characters") {
		StreamWin32TreeFiltered(subSrc, subDst, modLabel, true, true, 0, enqueue);
	} else if (subLower == L"images") {
		CreateDirAnyW(subDst.c_str());
		RecordDiscoveredPath(true, subDst);
		std::wstring sep(1, (wchar_t)92);
		const wchar_t* menuDirs[] = { L"icons", L"storymenu", L"menudifficulties", L"menucharacters", L"menubackgrounds" };
		for (size_t i = 0; i < 5; ++i) {
			std::wstring foundMenu = FindChildDirWin32(subSrc, menuDirs[i]);
			if (!foundMenu.empty()) {
				size_t pos = foundMenu.find_last_of((wchar_t)92);
				std::wstring leaf = (pos == std::wstring::npos) ? std::wstring(menuDirs[i]) : foundMenu.substr(pos + 1);
				StreamWin32TreeFiltered(foundMenu, subDst + sep + leaf, modLabel, true, false, 0, enqueue);
			}
		}
	}
}

static void StreamStage1AllModsWin32(
	const std::wstring& srcModsRoot,
	const std::wstring& dstModsRoot,
	bool& outHasLooseRoot,
	const AddWin32JobFn& enqueue)
{
	outHasLooseRoot = false;
	CreateDirAnyW(dstModsRoot.c_str());
	RecordDiscoveredPath(true, dstModsRoot);

	std::wstring sep(1, (wchar_t)92);
	std::wstring pattern = srcModsRoot + sep + (wchar_t)42;
	WIN32_FIND_DATAW fd = {};
	HANDLE h = OpenFindFirstAnyW(pattern.c_str(), &fd, FIND_FIRST_EX_LARGE_FETCH);
	if (h == INVALID_HANDLE_VALUE) return;

	do {
		if (IsDotEntry(fd.cFileName)) continue;
		if (fd.dwFileAttributes & FILE_ATTRIBUTE_HIDDEN) continue;
		std::wstring childSrc = srcModsRoot + sep + fd.cFileName;
		std::wstring childDst = dstModsRoot + sep + fd.cFileName;
		std::wstring lower = ToLowerWide(fd.cFileName);

		if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
			if (IsStage1RootFile(lower)) {
				enqueue(childSrc, childDst, "mods");
			}
			continue;
		}

		if (IsReservedModSubfolder(lower)) {
			outHasLooseRoot = true;
			StreamStage1SubfolderWin32(lower, childSrc, childDst, "mods", enqueue);
		} else {
			std::string modLabel = WideToUtf8(fd.cFileName);
			SetCurrentModLabel(modLabel);
			CreateDirAnyW(childDst.c_str());
			RecordDiscoveredPath(true, childDst);

			std::wstring modPat = childSrc + sep + (wchar_t)42;
			WIN32_FIND_DATAW mfd = {};
			HANDLE mh = OpenFindFirstAnyW(modPat.c_str(), &mfd, FIND_FIRST_EX_LARGE_FETCH);
			if (mh != INVALID_HANDLE_VALUE) {
				do {
					if (IsDotEntry(mfd.cFileName)) continue;
					if (mfd.dwFileAttributes & FILE_ATTRIBUTE_HIDDEN) continue;
					std::wstring mSrc = childSrc + sep + mfd.cFileName;
					std::wstring mDst = childDst + sep + mfd.cFileName;
					std::wstring mLower = ToLowerWide(mfd.cFileName);

					if (mfd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
						StreamStage1SubfolderWin32(mLower, mSrc, mDst, modLabel, enqueue);
					} else if (IsStage1RootFile(mLower)) {
						enqueue(mSrc, mDst, modLabel);
					}
				} while (FindNextFileW(mh, &mfd));
				FindClose(mh);
			}
		}
	} while (FindNextFileW(h, &fd));
	FindClose(h);
}

// ============================================================================
// STAGE 1 (BROKER): Streaming Scan+Cache via WinRT StorageFolder
// ============================================================================

static void RecordBrokerFolder(Windows::Storage::StorageFolder^ dstFolder)
{
	if (dstFolder != nullptr && dstFolder->Path != nullptr && dstFolder->Path->Length() > 0) {
		RecordDiscoveredPath(true, dstFolder->Path->Data());
	}
}

static void StreamBrokerTreeFiltered(
	Windows::Storage::StorageFolder^ srcFolder,
	Windows::Storage::StorageFolder^ dstFolder,
	const std::string& modLabel,
	bool skipHeavyMedia,
	bool jsonTxtOnly,
	int depth,
	const AddBrokerJobFn& enqueue)
{
	if (srcFolder == nullptr || dstFolder == nullptr || depth > 16) return;
	RecordBrokerFolder(dstFolder);
	try {
		auto filesOp = srcFolder->GetFilesAsync();
		auto dirsOp = srcFolder->GetFoldersAsync();

		auto files = WaitOp(filesOp, 30000);
		auto subDirs = WaitOp(dirsOp, 30000);

		if (files != nullptr) {
			unsigned int fCount = files->Size;
			for (unsigned int i = 0; i < fCount; ++i) {
				auto f = files->GetAt(i);
				if (f == nullptr || f->Name == nullptr) continue;
				std::wstring lower = ToLowerWide(f->Name->Data());
				if (jsonTxtOnly && !IsStage1TextOrScriptFile(lower)) continue;
				if (skipHeavyMedia && IsHeavyMediaFile(lower)) continue;
				enqueue(f, dstFolder, modLabel);
			}
		}

		if (subDirs != nullptr) {
			unsigned int dCount = subDirs->Size;
			for (unsigned int i = 0; i < dCount; ++i) {
				auto sf = subDirs->GetAt(i);
				if (sf == nullptr || sf->Name == nullptr) continue;
				const wchar_t* wname = sf->Name->Data();
				if (wname && wname[0] == (wchar_t)46) continue;
				auto dstSub = WaitOp(dstFolder->CreateFolderAsync(sf->Name, Windows::Storage::CreationCollisionOption::OpenIfExists), 15000);
				if (dstSub != nullptr) {
					StreamBrokerTreeFiltered(sf, dstSub, modLabel, skipHeavyMedia, jsonTxtOnly, depth + 1, enqueue);
				}
			}
		}
	} catch (...) {}
}

static void StreamBrokerSongsSkeletonOnly(
	Windows::Storage::StorageFolder^ srcSongs,
	Windows::Storage::StorageFolder^ dstSongs)
{
	if (srcSongs == nullptr || dstSongs == nullptr) return;
	RecordBrokerFolder(dstSongs);
	try {
		auto subDirs = WaitOp(srcSongs->GetFoldersAsync(), 20000);
		if (subDirs == nullptr) return;
		unsigned int dCount = subDirs->Size;
		for (unsigned int i = 0; i < dCount; ++i) {
			auto sf = subDirs->GetAt(i);
			if (sf == nullptr || sf->Name == nullptr) continue;
			const wchar_t* wname = sf->Name->Data();
			if (wname && wname[0] == (wchar_t)46) continue;
			if (dstSongs->Path != nullptr && dstSongs->Path->Length() > 0) {
				std::wstring sep(1, (wchar_t)92);
				std::wstring p = std::wstring(dstSongs->Path->Data()) + sep + wname;
				CreateDirectoryW(p.c_str(), nullptr);
				RecordDiscoveredPath(true, p);
			} else {
				auto sub = WaitOp(dstSongs->CreateFolderAsync(sf->Name, Windows::Storage::CreationCollisionOption::OpenIfExists), 10000);
				RecordBrokerFolder(sub);
			}
		}
	} catch (...) {}
}

static void StreamStage1SubfolderBroker(
	const std::wstring& subLower,
	Windows::Storage::StorageFolder^ subSrc,
	Windows::Storage::StorageFolder^ parentDst,
	const std::string& modLabel,
	const AddBrokerJobFn& enqueue)
{
	if (subSrc == nullptr || parentDst == nullptr) return;
	if (subLower != L"weeks" && subLower != L"data" && subLower != L"songs" &&
		subLower != L"stages" && subLower != L"characters" && subLower != L"images" &&
		subLower != L"scripts" && subLower != L"custom_events" && subLower != L"custom_notetypes" &&
		subLower != L"shaders" && subLower != L"fonts") {
		return;
	}

	auto subDst = WaitOp(parentDst->CreateFolderAsync(subSrc->Name, Windows::Storage::CreationCollisionOption::OpenIfExists), 15000);
	if (subDst == nullptr) return;
	RecordBrokerFolder(subDst);

	if (subLower == L"weeks" || subLower == L"data" || subLower == L"scripts" ||
		subLower == L"custom_events" || subLower == L"custom_notetypes" ||
		subLower == L"shaders" || subLower == L"fonts") {
		StreamBrokerTreeFiltered(subSrc, subDst, modLabel, true, false, 0, enqueue);
	} else if (subLower == L"songs") {
		StreamBrokerSongsSkeletonOnly(subSrc, subDst);
	} else if (subLower == L"stages" || subLower == L"characters") {
		StreamBrokerTreeFiltered(subSrc, subDst, modLabel, true, true, 0, enqueue);
	} else if (subLower == L"images") {
		auto imgDirs = WaitOp(subSrc->GetFoldersAsync(), 20000);
		if (imgDirs != nullptr) {
			unsigned int ic = imgDirs->Size;
			for (unsigned int i = 0; i < ic; ++i) {
				auto idir = imgDirs->GetAt(i);
				if (idir == nullptr || idir->Name == nullptr) continue;
				std::wstring ilower = ToLowerWide(idir->Name->Data());
				if (IsStage1MenuImageFolder(ilower)) {
					auto iDst = WaitOp(subDst->CreateFolderAsync(idir->Name, Windows::Storage::CreationCollisionOption::OpenIfExists), 15000);
					if (iDst != nullptr) {
						StreamBrokerTreeFiltered(idir, iDst, modLabel, true, false, 0, enqueue);
					}
				}
			}
		}
	}
}

static void StreamStage1AllModsBroker(
	Windows::Storage::StorageFolder^ srcModsRoot,
	Windows::Storage::StorageFolder^ dstModsRoot,
	bool& outHasLooseRoot,
	const AddBrokerJobFn& enqueue)
{
	outHasLooseRoot = false;
	if (srcModsRoot == nullptr || dstModsRoot == nullptr) return;
	RecordBrokerFolder(dstModsRoot);

	try {
		auto topFilesOp = srcModsRoot->GetFilesAsync();
		auto topDirsOp = srcModsRoot->GetFoldersAsync();
		auto topFiles = WaitOp(topFilesOp, 20000);
		auto topDirs = WaitOp(topDirsOp, 20000);

		if (topFiles != nullptr) {
			unsigned int fc = topFiles->Size;
			for (unsigned int i = 0; i < fc; ++i) {
				auto f = topFiles->GetAt(i);
				if (f == nullptr || f->Name == nullptr) continue;
				if (IsStage1RootFile(ToLowerWide(f->Name->Data()))) {
					enqueue(f, dstModsRoot, "mods");
				}
			}
		}

		if (topDirs != nullptr) {
			unsigned int dc = topDirs->Size;
			for (unsigned int i = 0; i < dc; ++i) {
				auto d = topDirs->GetAt(i);
				if (d == nullptr || d->Name == nullptr) continue;
				const wchar_t* wname = d->Name->Data();
				if (wname && wname[0] == (wchar_t)46) continue;
				std::wstring lower = ToLowerWide(wname);

				if (IsReservedModSubfolder(lower)) {
					outHasLooseRoot = true;
					StreamStage1SubfolderBroker(lower, d, dstModsRoot, "mods", enqueue);
				} else {
					std::string modLabel = WideToUtf8(wname);
					SetCurrentModLabel(modLabel);
					auto modDst = WaitOp(dstModsRoot->CreateFolderAsync(d->Name, Windows::Storage::CreationCollisionOption::OpenIfExists), 15000);
					if (modDst == nullptr) continue;
					RecordBrokerFolder(modDst);

					auto mFilesOp = d->GetFilesAsync();
					auto mDirsOp = d->GetFoldersAsync();
					auto mFiles = WaitOp(mFilesOp, 20000);
					auto mDirs = WaitOp(mDirsOp, 20000);

					if (mFiles != nullptr) {
						unsigned int mfc = mFiles->Size;
						for (unsigned int k = 0; k < mfc; ++k) {
							auto mf = mFiles->GetAt(k);
							if (mf == nullptr || mf->Name == nullptr) continue;
							if (IsStage1RootFile(ToLowerWide(mf->Name->Data()))) {
								enqueue(mf, modDst, modLabel);
							}
						}
					}

					if (mDirs != nullptr) {
						unsigned int mdc = mDirs->Size;
						for (unsigned int k = 0; k < mdc; ++k) {
							auto md = mDirs->GetAt(k);
							if (md == nullptr || md->Name == nullptr) continue;
							StreamStage1SubfolderBroker(ToLowerWide(md->Name->Data()), md, modDst, modLabel, enqueue);
						}
					}
				}
			}
		}
	} catch (...) {}
}

// ============================================================================
// STAGE 2: Surgical Per-Song Asset Sync (Only Resources Used By Current Song!)
// ============================================================================

struct LeafRule {
	wchar_t kind; // S = exact stem/dir, P = prefix, D = directory tree
	std::wstring leafLower;
};

static std::unordered_map<std::wstring, std::vector<LeafRule>> BuildGroupedSongRules(const std::vector<std::wstring>& rawSpecs)
{
	std::unordered_map<std::wstring, std::vector<LeafRule>> grouped;
	std::unordered_set<std::wstring> dedup;

	auto addConcrete = [&](wchar_t kind, const std::wstring& relRaw) {
		std::wstring rel = NormalizeSlashWide(relRaw);
		while (!rel.empty() && rel.front() == (wchar_t)47) rel.erase(0, 1);
		while (!rel.empty() && rel.back() == (wchar_t)47) rel.pop_back();
		if (rel.empty()) return;

		std::wstring relLower = ToLowerWide(rel);
		std::wstring dkey = std::wstring(1, kind) + L"|" + relLower;
		if (!dedup.insert(dkey).second) return;

		size_t slash = relLower.find_last_of((wchar_t)47);
		if (slash == std::wstring::npos || slash == 0 || slash + 1 >= relLower.size()) return;
		std::wstring parentLower = relLower.substr(0, slash);
		std::wstring leafLower = relLower.substr(slash + 1);
		grouped[parentLower].push_back({ kind, leafLower });
	};

	for (const auto& spec : rawSpecs) {
		if (spec.size() < 3 || spec[1] != (wchar_t)124) continue;
		wchar_t kind = spec[0];
		std::wstring payload = spec.substr(2);
		if (kind == L"A"[0]) {
			addConcrete(L"S"[0], L"images/" + payload);
			addConcrete(L"S"[0], L"sounds/" + payload);
			addConcrete(L"S"[0], L"music/" + payload);
			addConcrete(L"S"[0], L"videos/" + payload);
		} else if (kind == L"S"[0] || kind == L"P"[0] || kind == L"D"[0]) {
			addConcrete(kind, payload);
		}
	}

	return grouped;
}

static bool MatchesDirRule(const std::wstring& dirLower, const std::vector<LeafRule>& rules)
{
	for (const auto& r : rules) {
		if (r.kind == L"D"[0] || r.kind == L"S"[0]) {
			if (dirLower == r.leafLower) return true;
		} else if (r.kind == L"P"[0]) {
			if (dirLower.size() >= r.leafLower.size() &&
				dirLower.compare(0, r.leafLower.size(), r.leafLower) == 0) {
				return true;
			}
		}
	}
	return false;
}

static bool MatchesFileRule(const std::wstring& fileLower, const std::wstring& stemLower, const std::vector<LeafRule>& rules)
{
	for (const auto& r : rules) {
		if (r.kind == L"S"[0]) {
			if (stemLower == r.leafLower || fileLower == r.leafLower) return true;
		} else if (r.kind == L"P"[0]) {
			if (stemLower.size() >= r.leafLower.size() &&
				stemLower.compare(0, r.leafLower.size(), r.leafLower) == 0) {
				return true;
			}
		}
	}
	return false;
}

static bool ResolveRelDirPairWin32(
	const std::wstring& modSrcRoot,
	const std::wstring& modDstRoot,
	const std::wstring& relSlashLower,
	bool rootLooseOnly,
	std::unordered_map<std::wstring, std::pair<std::wstring, std::wstring>>& dirCache,
	std::wstring& outSrc,
	std::wstring& outDst)
{
	auto it = dirCache.find(relSlashLower);
	if (it != dirCache.end()) {
		outSrc = it->second.first;
		outDst = it->second.second;
		return !outSrc.empty();
	}

	std::wstring sep(1, (wchar_t)92);
	std::wstring curSrc = modSrcRoot;
	std::wstring curDst = modDstRoot;
	std::wstring builtRel;

	size_t pos = 0;
	int depth = 0;
	while (pos <= relSlashLower.size()) {
		size_t nextSlash = relSlashLower.find((wchar_t)47, pos);
		std::wstring seg = (nextSlash == std::wstring::npos) ? relSlashLower.substr(pos) : relSlashLower.substr(pos, nextSlash - pos);
		if (!seg.empty()) {
			if (depth == 0 && rootLooseOnly && !IsReservedModSubfolder(seg)) {
				dirCache[relSlashLower] = { std::wstring(), std::wstring() };
				return false;
			}
			builtRel = builtRel.empty() ? seg : (builtRel + L"/" + seg);
			auto subIt = dirCache.find(builtRel);
			if (subIt != dirCache.end()) {
				if (subIt->second.first.empty()) {
					dirCache[relSlashLower] = { std::wstring(), std::wstring() };
					return false;
				}
				curSrc = subIt->second.first;
				curDst = subIt->second.second;
			} else {
				std::wstring foundSrc = FindChildDirWin32(curSrc, seg);
				if (foundSrc.empty()) {
					dirCache[builtRel] = { std::wstring(), std::wstring() };
					dirCache[relSlashLower] = { std::wstring(), std::wstring() };
					return false;
				}
				size_t lastSep = foundSrc.find_last_of((wchar_t)92);
				std::wstring exactLeaf = (lastSep == std::wstring::npos) ? seg : foundSrc.substr(lastSep + 1);
				curSrc = foundSrc;
				curDst = curDst + sep + exactLeaf;
				CreateDirAnyW(curDst.c_str());
				RecordDiscoveredPath(true, curDst);
				dirCache[builtRel] = { curSrc, curDst };
			}
			depth++;
		}
		if (nextSlash == std::wstring::npos) break;
		pos = nextSlash + 1;
	}

	outSrc = curSrc;
	outDst = curDst;
	return !outSrc.empty();
}

static void StreamWin32SurgicalModAssets(
	const std::wstring& modSrcDir,
	const std::wstring& modDstDir,
	const std::string& modLabel,
	bool rootLooseOnly,
	const std::unordered_map<std::wstring, std::vector<LeafRule>>& groupedRules,
	const AddWin32JobFn& enqueue)
{
	if (groupedRules.empty()) return;
	std::unordered_map<std::wstring, std::pair<std::wstring, std::wstring>> dirCache;
	std::wstring sep(1, (wchar_t)92);

	for (const auto& kv : groupedRules) {
		const std::wstring& parentRelLower = kv.first;
		const std::vector<LeafRule>& rules = kv.second;
		if (rules.empty()) continue;

		std::wstring parentSrc, parentDst;
		if (!ResolveRelDirPairWin32(modSrcDir, modDstDir, parentRelLower, rootLooseOnly, dirCache, parentSrc, parentDst)) {
			continue;
		}

		std::wstring pattern = parentSrc + sep + (wchar_t)42;
		WIN32_FIND_DATAW fd = {};
		HANDLE h = OpenFindFirstAnyW(pattern.c_str(), &fd, FIND_FIRST_EX_LARGE_FETCH);
		if (h == INVALID_HANDLE_VALUE) continue;

		do {
			if (IsDotEntry(fd.cFileName)) continue;
			if (fd.dwFileAttributes & FILE_ATTRIBUTE_HIDDEN) continue;

			std::wstring nameLower = ToLowerWide(fd.cFileName);
			std::wstring childSrc = parentSrc + sep + fd.cFileName;
			std::wstring childDst = parentDst + sep + fd.cFileName;

			if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
				if (MatchesDirRule(nameLower, rules)) {
					StreamWin32TreeFiltered(childSrc, childDst, modLabel, false, false, 0, enqueue);
				}
			} else {
				std::wstring stemLower = StripExtensionLower(nameLower);
				if (MatchesFileRule(nameLower, stemLower, rules)) {
					enqueue(childSrc, childDst, modLabel);
				}
			}
		} while (FindNextFileW(h, &fd));
		FindClose(h);
	}
}

static void StreamWin32SongAudioOnly(
	const std::wstring& modSrcDir,
	const std::wstring& modDstDir,
	const std::string& modLabel,
	const std::vector<std::wstring>& targetSongs,
	const AddWin32JobFn& enqueue)
{
	if (targetSongs.empty()) return;
	std::wstring srcSongs = FindChildDirWin32(modSrcDir, L"songs");
	if (srcSongs.empty()) return;

	std::wstring sep(1, (wchar_t)92);
	std::wstring dstSongs = modDstDir + sep + L"songs";
	CreateDirAnyW(dstSongs.c_str());
	RecordDiscoveredPath(true, dstSongs);

	std::wstring pattern = srcSongs + sep + (wchar_t)42;
	WIN32_FIND_DATAW fd = {};
	HANDLE h = OpenFindFirstAnyW(pattern.c_str(), &fd, FIND_FIRST_EX_LARGE_FETCH);
	if (h == INVALID_HANDLE_VALUE) return;

	do {
		if (IsDotEntry(fd.cFileName)) continue;
		if (fd.dwFileAttributes & FILE_ATTRIBUTE_HIDDEN) continue;
		if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) continue;
		if (MatchesAnySongTarget(fd.cFileName, targetSongs)) {
			StreamWin32TreeFiltered(
				srcSongs + sep + fd.cFileName,
				dstSongs + sep + fd.cFileName,
				modLabel,
				false,
				false,
				0,
				enqueue);
		}
	} while (FindNextFileW(h, &fd));
	FindClose(h);
}

static Windows::Storage::StorageFolder^ FindChildFolderBroker(
	Windows::Storage::StorageFolder^ parent,
	const std::wstring& targetName)
{
	if (parent == nullptr || targetName.empty()) return nullptr;
	try {
		auto directItem = WaitOp(parent->TryGetItemAsync(ref new Platform::String(targetName.c_str())), 10000);
		if (directItem != nullptr && directItem->IsOfType(Windows::Storage::StorageItemTypes::Folder)) {
			return safe_cast<Windows::Storage::StorageFolder^>(directItem);
		}
		std::wstring targetLower = ToLowerWide(targetName);
		auto dirs = WaitOp(parent->GetFoldersAsync(), 20000);
		if (dirs != nullptr) {
			unsigned int dc = dirs->Size;
			for (unsigned int i = 0; i < dc; ++i) {
				auto d = dirs->GetAt(i);
				if (d != nullptr && d->Name != nullptr && ToLowerWide(d->Name->Data()) == targetLower) {
					return d;
				}
			}
		}
	} catch (...) {}
	return nullptr;
}

struct BrokerDirCacheEntry {
	std::wstring relLower;
	Windows::Storage::StorageFolder^ src;
	Windows::Storage::StorageFolder^ dst;
};

static bool ResolveRelDirPairBroker(
	Windows::Storage::StorageFolder^ modSrcRoot,
	Windows::Storage::StorageFolder^ modDstRoot,
	const std::wstring& relSlashLower,
	bool rootLooseOnly,
	std::vector<BrokerDirCacheEntry>& cache,
	Windows::Storage::StorageFolder^& outSrc,
	Windows::Storage::StorageFolder^& outDst)
{
	for (const auto& e : cache) {
		if (e.relLower == relSlashLower) {
			outSrc = e.src;
			outDst = e.dst;
			return (outSrc != nullptr && outDst != nullptr);
		}
	}

	Windows::Storage::StorageFolder^ curSrc = modSrcRoot;
	Windows::Storage::StorageFolder^ curDst = modDstRoot;
	std::wstring builtRel;

	size_t pos = 0;
	int depth = 0;
	while (pos <= relSlashLower.size()) {
		size_t nextSlash = relSlashLower.find((wchar_t)47, pos);
		std::wstring seg = (nextSlash == std::wstring::npos) ? relSlashLower.substr(pos) : relSlashLower.substr(pos, nextSlash - pos);
		if (!seg.empty()) {
			if (depth == 0 && rootLooseOnly && !IsReservedModSubfolder(seg)) {
				cache.push_back({ relSlashLower, nullptr, nullptr });
				return false;
			}
			builtRel = builtRel.empty() ? seg : (builtRel + L"/" + seg);
			bool hit = false;
			for (const auto& e : cache) {
				if (e.relLower == builtRel) {
					hit = true;
					curSrc = e.src;
					curDst = e.dst;
					break;
				}
			}
			if (hit) {
				if (curSrc == nullptr || curDst == nullptr) {
					cache.push_back({ relSlashLower, nullptr, nullptr });
					return false;
				}
			} else {
				auto foundSrc = FindChildFolderBroker(curSrc, seg);
				if (foundSrc == nullptr) {
					cache.push_back({ builtRel, nullptr, nullptr });
					cache.push_back({ relSlashLower, nullptr, nullptr });
					return false;
				}
				auto nextDst = WaitOp(curDst->CreateFolderAsync(foundSrc->Name, Windows::Storage::CreationCollisionOption::OpenIfExists), 15000);
				if (nextDst == nullptr) {
					cache.push_back({ builtRel, nullptr, nullptr });
					cache.push_back({ relSlashLower, nullptr, nullptr });
					return false;
				}
				RecordBrokerFolder(nextDst);
				curSrc = foundSrc;
				curDst = nextDst;
				cache.push_back({ builtRel, curSrc, curDst });
			}
			depth++;
		}
		if (nextSlash == std::wstring::npos) break;
		pos = nextSlash + 1;
	}

	outSrc = curSrc;
	outDst = curDst;
	return (outSrc != nullptr && outDst != nullptr);
}

static void StreamBrokerSurgicalModAssets(
	Windows::Storage::StorageFolder^ modSrc,
	Windows::Storage::StorageFolder^ modDst,
	const std::string& modLabel,
	bool rootLooseOnly,
	const std::unordered_map<std::wstring, std::vector<LeafRule>>& groupedRules,
	const AddBrokerJobFn& enqueue)
{
	if (modSrc == nullptr || modDst == nullptr || groupedRules.empty()) return;
	std::vector<BrokerDirCacheEntry> dirCache;

	for (const auto& kv : groupedRules) {
		const std::wstring& parentRelLower = kv.first;
		const std::vector<LeafRule>& rules = kv.second;
		if (rules.empty()) continue;

		Windows::Storage::StorageFolder^ parentSrc = nullptr;
		Windows::Storage::StorageFolder^ parentDst = nullptr;
		if (!ResolveRelDirPairBroker(modSrc, modDst, parentRelLower, rootLooseOnly, dirCache, parentSrc, parentDst)) {
			continue;
		}

		try {
			auto filesOp = parentSrc->GetFilesAsync();
			auto dirsOp = parentSrc->GetFoldersAsync();
			auto files = WaitOp(filesOp, 25000);
			auto subDirs = WaitOp(dirsOp, 25000);

			if (files != nullptr) {
				unsigned int fc = files->Size;
				for (unsigned int i = 0; i < fc; ++i) {
					auto f = files->GetAt(i);
					if (f == nullptr || f->Name == nullptr) continue;
					std::wstring fLower = ToLowerWide(f->Name->Data());
					std::wstring stemLower = StripExtensionLower(fLower);
					if (MatchesFileRule(fLower, stemLower, rules)) {
						enqueue(f, parentDst, modLabel);
					}
				}
			}

			if (subDirs != nullptr) {
				unsigned int dc = subDirs->Size;
				for (unsigned int i = 0; i < dc; ++i) {
					auto sf = subDirs->GetAt(i);
					if (sf == nullptr || sf->Name == nullptr) continue;
					const wchar_t* wname = sf->Name->Data();
					if (wname && wname[0] == (wchar_t)46) continue;
					std::wstring dLower = ToLowerWide(wname);
					if (MatchesDirRule(dLower, rules)) {
						auto dstSub = WaitOp(parentDst->CreateFolderAsync(sf->Name, Windows::Storage::CreationCollisionOption::OpenIfExists), 15000);
						if (dstSub != nullptr) {
							StreamBrokerTreeFiltered(sf, dstSub, modLabel, false, false, 0, enqueue);
						}
					}
				}
			}
		} catch (...) {}
	}
}

static void StreamBrokerSongAudioOnly(
	Windows::Storage::StorageFolder^ modSrc,
	Windows::Storage::StorageFolder^ modDst,
	const std::string& modLabel,
	const std::vector<std::wstring>& targetSongs,
	const AddBrokerJobFn& enqueue)
{
	if (modSrc == nullptr || modDst == nullptr || targetSongs.empty()) return;
	auto srcSongs = FindChildFolderBroker(modSrc, L"songs");
	if (srcSongs == nullptr) return;
	auto dstSongs = WaitOp(modDst->CreateFolderAsync(srcSongs->Name, Windows::Storage::CreationCollisionOption::OpenIfExists), 15000);
	if (dstSongs == nullptr) return;
	RecordBrokerFolder(dstSongs);

	try {
		auto songDirs = WaitOp(srcSongs->GetFoldersAsync(), 20000);
		if (songDirs == nullptr) return;
		unsigned int sc = songDirs->Size;
		for (unsigned int i = 0; i < sc; ++i) {
			auto sd = songDirs->GetAt(i);
			if (sd == nullptr || sd->Name == nullptr) continue;
			if (MatchesAnySongTarget(sd->Name->Data(), targetSongs)) {
				auto dstSongSub = WaitOp(dstSongs->CreateFolderAsync(sd->Name, Windows::Storage::CreationCollisionOption::OpenIfExists), 15000);
				if (dstSongSub != nullptr) {
					StreamBrokerTreeFiltered(sd, dstSongSub, modLabel, false, false, 0, enqueue);
				}
			}
		}
	} catch (...) {}
}

// ============================================================================
// ENTRYPOINT 1: Instant Direct-USB FromApp Mode (g_usbMode = 3) + Fallback Sync
// ============================================================================

struct LocalIndexItem {
	char kind; // 68=D, 70=F, 73=I
	std::wstring normSlash;
};

static Windows::Storage::StorageFolder^ ResolveBrokerFolderForWinPathMta(const std::wstring& dirWin32, std::wstring& outCachePrefixLower)
{
	if (dirWin32.empty()) return nullptr;
	std::wstring clean = dirWin32;
	for (auto& c : clean) { if (c == (wchar_t)47) c = (wchar_t)92; }
	while (clean.size() > 3 && clean.back() == (wchar_t)92) clean.pop_back();
	std::wstring cleanLower = ToLowerWide(clean);

	Windows::Storage::StorageFolder^ rootFolder = nullptr;
	std::wstring rootPrefixLower;
	EnterCriticalSection(&g_brokerCacheLock);
	if (g_brokerUsbModsFolder != nullptr && !g_brokerUsbModsPathLower.empty() &&
		(cleanLower == g_brokerUsbModsPathLower ||
		 (cleanLower.size() > g_brokerUsbModsPathLower.size() + 1 &&
		  cleanLower.compare(0, g_brokerUsbModsPathLower.size(), g_brokerUsbModsPathLower) == 0 &&
		  cleanLower[g_brokerUsbModsPathLower.size()] == (wchar_t)92))) {
		rootFolder = g_brokerUsbModsFolder;
		rootPrefixLower = g_brokerUsbModsPathLower;
	}
	LeaveCriticalSection(&g_brokerCacheLock);

	if (rootFolder == nullptr) {
		try {
			return WaitOp(Windows::Storage::StorageFolder::GetFolderFromPathAsync(ref new Platform::String(clean.c_str())), 8000);
		} catch (...) {
			return nullptr;
		}
	}

	if (cleanLower == rootPrefixLower) {
		outCachePrefixLower.clear();
		return rootFolder;
	}

	std::wstring rel = clean.substr(rootPrefixLower.size() + 1);
	std::wstring relLower = ToLowerWide(rel);
	outCachePrefixLower = relLower;

	Windows::Storage::StorageFolder^ cur = nullptr;
	EnterCriticalSection(&g_brokerCacheLock);
	auto it = g_brokerDirCache.find(relLower);
	if (it != g_brokerDirCache.end()) cur = it->second;
	LeaveCriticalSection(&g_brokerCacheLock);
	if (cur != nullptr) return cur;

	cur = rootFolder;
	std::wstring built;
	size_t pos = 0;
	while (pos <= rel.size() && cur != nullptr) {
		size_t nxt = rel.find((wchar_t)92, pos);
		std::wstring seg = (nxt == std::wstring::npos) ? rel.substr(pos) : rel.substr(pos, nxt - pos);
		if (!seg.empty()) {
			built = built.empty() ? seg : (built + std::wstring(1, (wchar_t)92) + seg);
			std::wstring builtLower = ToLowerWide(built);
			Windows::Storage::StorageFolder^ cached = nullptr;
			EnterCriticalSection(&g_brokerCacheLock);
			auto subIt = g_brokerDirCache.find(builtLower);
			if (subIt != g_brokerDirCache.end()) cached = subIt->second;
			LeaveCriticalSection(&g_brokerCacheLock);
			if (cached != nullptr) {
				cur = cached;
			} else {
				auto child = FindChildFolderBroker(cur, seg);
				EnterCriticalSection(&g_brokerCacheLock);
				g_brokerDirCache[builtLower] = child;
				LeaveCriticalSection(&g_brokerCacheLock);
				cur = child;
			}
		}
		if (nxt == std::wstring::npos) break;
		pos = nxt + 1;
	}
	return cur;
}

static std::string ListBrokerDirEntriesMta(const std::wstring& dirWin32, bool typed)
{
	std::wstring prefixLower;
	auto folder = ResolveBrokerFolderForWinPathMta(dirWin32, prefixLower);
	if (folder == nullptr) {
		std::wstring cleanLower = ToLowerWide(dirWin32);
		for (auto& c : cleanLower) { if (c == (wchar_t)47) c = (wchar_t)92; }
		while (cleanLower.size() > 3 && cleanLower.back() == (wchar_t)92) cleanLower.pop_back();
		EnterCriticalSection(&g_brokerCacheLock);
		g_brokerMissingDirsLower.insert(cleanLower);
		LeaveCriticalSection(&g_brokerCacheLock);
		return std::string();
	}

	std::string out;
	try {
		auto dirs = WaitOp(folder->GetFoldersAsync(), 15000);
		auto files = WaitOp(folder->GetFilesAsync(), 15000);
		if (dirs != nullptr) {
			unsigned int dc = dirs->Size;
			for (unsigned int i = 0; i < dc; ++i) {
				auto d = dirs->GetAt(i);
				if (d == nullptr || d->Name == nullptr) continue;
				const wchar_t* wn = d->Name->Data();
				if (IsDotEntry(wn)) continue;
				std::wstring childRelLower = prefixLower.empty() ? ToLowerWide(wn) : (prefixLower + std::wstring(1, (wchar_t)92) + ToLowerWide(wn));
				EnterCriticalSection(&g_brokerCacheLock);
				g_brokerDirCache[childRelLower] = d;
				LeaveCriticalSection(&g_brokerCacheLock);
				std::string name = WideToUtf8(wn);
				if (!name.empty()) {
					if (!out.empty()) out.push_back((char)10);
					if (typed) out.append("D|");
					out.append(name);
				}
			}
		}
		if (files != nullptr) {
			unsigned int fc = files->Size;
			for (unsigned int i = 0; i < fc; ++i) {
				auto f = files->GetAt(i);
				if (f == nullptr || f->Name == nullptr) continue;
				const wchar_t* wn = f->Name->Data();
				if (IsDotEntry(wn)) continue;
				std::string name = WideToUtf8(wn);
				if (!name.empty()) {
					if (!out.empty()) out.push_back((char)10);
					if (typed) out.append("F|");
					out.append(name);
				}
			}
		}
	} catch (...) {}
	return out;
}

static bool IsUnderPrefixWideLower(const std::wstring& pathLower, const std::wstring& prefixLower, bool allowExact)
{
	if (prefixLower.empty()) return false;
	if (pathLower.size() == prefixLower.size()) {
		return allowExact && (pathLower == prefixLower);
	}
	return pathLower.size() > prefixLower.size() + 1 &&
		pathLower.compare(0, prefixLower.size(), prefixLower) == 0 &&
		pathLower[prefixLower.size()] == (wchar_t)92;
}

static void RunOnMtaFast(const std::function<void()>& fn)
{
	EnsureUsbInit();
	EnterCriticalSection(&g_mtaCallLock);
	if (!g_mtaWorkerStarted) {
		g_mtaReqEvent = CreateEventExW(nullptr, nullptr, 0, EVENT_ALL_ACCESS);
		g_mtaDoneEvent = CreateEventExW(nullptr, nullptr, 0, EVENT_ALL_ACCESS);
		if (g_mtaReqEvent != nullptr && g_mtaDoneEvent != nullptr) {
			g_mtaWorkerStarted = true;
			std::thread([]() {
				RoInitialize(RO_INIT_MULTITHREADED);
				for (;;) {
					WaitForSingleObjectEx(g_mtaReqEvent, INFINITE, FALSE);
					const std::function<void()>* task = g_mtaPendingTask;
					g_mtaPendingTask = nullptr;
					if (task != nullptr) {
						try { (*task)(); } catch (...) {}
					}
					SetEvent(g_mtaDoneEvent);
				}
			}).detach();
		}
	}
	if (g_mtaWorkerStarted) {
		g_mtaPendingTask = &fn;
		SetEvent(g_mtaReqEvent);
		WaitForSingleObjectEx(g_mtaDoneEvent, INFINITE, FALSE);
		LeaveCriticalSection(&g_mtaCallLock);
		return;
	}
	LeaveCriticalSection(&g_mtaCallLock);
	std::thread([&]() {
		RoInitialize(RO_INIT_MULTITHREADED);
		fn();
	}).join();
}

static std::string ListBrokerDirEntriesFallback(const std::wstring& dirWin32, bool typed)
{
	if (dirWin32.empty()) return std::string();
	EnsureUsbInit();

	std::wstring clean = dirWin32;
	for (auto& c : clean) { if (c == (wchar_t)47) c = (wchar_t)92; }
	while (clean.size() > 3 && clean.back() == (wchar_t)92) clean.pop_back();
	std::wstring cleanLower = ToLowerWide(clean);

	EnterCriticalSection(&g_brokerCacheLock);
	bool inUsbScope = IsUnderPrefixWideLower(cleanLower, g_brokerUsbModsPathLower, true) ||
		IsUnderPrefixWideLower(cleanLower, g_brokerUsbXboxPathLower, true);
	bool alreadyMissing = inUsbScope && (g_brokerMissingDirsLower.find(cleanLower) != g_brokerMissingDirsLower.end());
	LeaveCriticalSection(&g_brokerCacheLock);
	if (!inUsbScope || alreadyMissing) {
		return std::string();
	}

	APTTYPE aptType = APTTYPE_CURRENT;
	APTTYPEQUALIFIER aptQual = APTTYPEQUALIFIER_NONE;
	if (SUCCEEDED(CoGetApartmentType(&aptType, &aptQual)) &&
		(aptType == APTTYPE_STA || aptType == APTTYPE_MAINSTA)) {
		std::string result;
		RunOnMtaFast([&]() {
			result = ListBrokerDirEntriesMta(clean, typed);
		});
		return result;
	}
	return ListBrokerDirEntriesMta(clean, typed);
}

static void CollectDirOneLevelLocal(
	const std::wstring& dirWin32,
	std::vector<LocalIndexItem>& outItems,
	std::vector<std::wstring>* outChildDirsWin32 = nullptr)
{
	std::wstring sep(1, (wchar_t)92);
	std::wstring normDir = NormalizeSlashWide(dirWin32);
	bool dirExists = false;

	std::wstring pattern = dirWin32 + sep + (wchar_t)42;
	WIN32_FIND_DATAW fd = {};
	HANDLE h = OpenFindFirstAnyW(pattern.c_str(), &fd, FIND_FIRST_EX_LARGE_FETCH);
	if (h != INVALID_HANDLE_VALUE) {
		dirExists = true;
		outItems.push_back({ (char)68, normDir }); // D
		do {
			if (IsDotEntry(fd.cFileName)) continue;
			std::wstring childWin = dirWin32 + sep + fd.cFileName;
			std::wstring childNorm = NormalizeSlashWide(childWin);
			const bool isDir = (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
			outItems.push_back({ isDir ? (char)68 : (char)70, childNorm }); // D or F
			if (isDir && outChildDirsWin32 != nullptr) {
				outChildDirsWin32->push_back(childWin);
			} else if (!isDir) {
				LONG probeReady = InterlockedCompareExchange(&g_keepAliveProbeReady, 0, 0);
				const bool isBig = (fd.nFileSizeHigh > 0 || fd.nFileSizeLow >= 4096u);
				if (probeReady < 2 && (probeReady == 0 || isBig)) {
					EnterCriticalSection(&g_usbLock);
					if (g_usbMode == 3 && !g_usbSrcModsWin32.empty() && childWin.size() > g_usbSrcModsWin32.size()) {
						if (g_keepAliveProbeFile.empty() || isBig) {
							g_keepAliveProbeFile = childWin;
							InterlockedExchange(&g_keepAliveProbeReady, isBig ? 2 : 1);
						}
					}
					LeaveCriticalSection(&g_usbLock);
				}
			}
		} while (FindNextFileW(h, &fd));
		FindClose(h);
	} else if (GetLastError() == ERROR_ACCESS_DENIED) {
		std::wstring prefixLower;
		auto folder = ResolveBrokerFolderForWinPathMta(dirWin32, prefixLower);
		if (folder != nullptr) {
			dirExists = true;
			outItems.push_back({ (char)68, normDir }); // D
			try {
				auto dirs = WaitOp(folder->GetFoldersAsync(), 15000);
				auto files = WaitOp(folder->GetFilesAsync(), 15000);
				if (dirs != nullptr) {
					unsigned int dc = dirs->Size;
					for (unsigned int i = 0; i < dc; ++i) {
						auto d = dirs->GetAt(i);
						if (d == nullptr || d->Name == nullptr) continue;
						const wchar_t* wn = d->Name->Data();
						if (IsDotEntry(wn)) continue;
						std::wstring childRelLower = prefixLower.empty() ? ToLowerWide(wn) : (prefixLower + std::wstring(1, (wchar_t)92) + ToLowerWide(wn));
						EnterCriticalSection(&g_brokerCacheLock);
						g_brokerDirCache[childRelLower] = d;
						LeaveCriticalSection(&g_brokerCacheLock);
						std::wstring childWin = dirWin32 + sep + wn;
						outItems.push_back({ (char)68, NormalizeSlashWide(childWin) });
						if (outChildDirsWin32 != nullptr) outChildDirsWin32->push_back(childWin);
					}
				}
				if (files != nullptr) {
					unsigned int fc = files->Size;
					for (unsigned int i = 0; i < fc; ++i) {
						auto f = files->GetAt(i);
						if (f == nullptr || f->Name == nullptr) continue;
						const wchar_t* wn = f->Name->Data();
						if (IsDotEntry(wn)) continue;
						std::wstring childWin = dirWin32 + sep + wn;
						outItems.push_back({ (char)70, NormalizeSlashWide(childWin) });
					}
				}
			} catch (...) {}
		}
	}

	if (dirExists) {
		outItems.push_back({ (char)73, normDir }); // I = immediate children completely listed!
	}
}

static void FlushLocalIndexBatch(const std::vector<LocalIndexItem>& items)
{
	if (items.empty()) return;
	EnterCriticalSection(&g_usbLock);
	for (const auto& it : items) {
		if (it.kind == (char)73) {
			RecordIndexedDirInternalLocked(it.normSlash);
		} else {
			RecordDiscoveredPathInternalLocked(it.kind == (char)68, it.normSlash);
		}
	}
	LeaveCriticalSection(&g_usbLock);
}

static Windows::Storage::StorageFolder^ ResolveUsbParentFolderMta(const std::wstring& winPath, std::wstring& outLeafName, bool& outInUsbRoot)
{
	outLeafName.clear();
	outInUsbRoot = false;
	Windows::Storage::StorageFolder^ rootFolder = nullptr;
	std::wstring rootPrefixLower;
	std::wstring pathLower = ToLowerWide(winPath);
	EnterCriticalSection(&g_brokerCacheLock);
	if (g_brokerUsbModsFolder != nullptr && IsUnderPrefixWideLower(pathLower, g_brokerUsbModsPathLower, false)) {
		rootFolder = g_brokerUsbModsFolder;
		rootPrefixLower = g_brokerUsbModsPathLower;
	} else if (g_brokerUsbXboxFolder != nullptr && IsUnderPrefixWideLower(pathLower, g_brokerUsbXboxPathLower, false)) {
		rootFolder = g_brokerUsbXboxFolder;
		rootPrefixLower = g_brokerUsbXboxPathLower;
	}
	LeaveCriticalSection(&g_brokerCacheLock);

	if (rootFolder == nullptr) {
		return nullptr;
	}
	outInUsbRoot = true;

	std::wstring rel = winPath.substr(rootPrefixLower.size() + 1);
	size_t lastSep = rel.find_last_of((wchar_t)92);
	std::wstring relParent = (lastSep == std::wstring::npos) ? std::wstring() : rel.substr(0, lastSep);
	outLeafName = (lastSep == std::wstring::npos) ? rel : rel.substr(lastSep + 1);
	if (outLeafName.empty()) {
		return nullptr;
	}

	Windows::Storage::StorageFolder^ parentFolder = rootFolder;
	if (!relParent.empty()) {
		std::wstring relParentLower = ToLowerWide(relParent);
		EnterCriticalSection(&g_brokerCacheLock);
		auto cit = g_brokerDirCache.find(relParentLower);
		if (cit != g_brokerDirCache.end()) {
			parentFolder = cit->second;
		}
		LeaveCriticalSection(&g_brokerCacheLock);

		if (parentFolder == nullptr || ToLowerWide(parentFolder->Path ? parentFolder->Path->Data() : L"").find(relParentLower) == std::wstring::npos) {
			parentFolder = rootFolder;
			std::wstring built;
			size_t pos = 0;
			while (pos <= relParent.size() && parentFolder != nullptr) {
				size_t nxt = relParent.find((wchar_t)92, pos);
				std::wstring seg = (nxt == std::wstring::npos) ? relParent.substr(pos) : relParent.substr(pos, nxt - pos);
				if (!seg.empty()) {
					built = built.empty() ? seg : (built + std::wstring(1, (wchar_t)92) + seg);
					std::wstring builtLower = ToLowerWide(built);
					Windows::Storage::StorageFolder^ cached = nullptr;
					EnterCriticalSection(&g_brokerCacheLock);
					auto itSub = g_brokerDirCache.find(builtLower);
					if (itSub != g_brokerDirCache.end()) cached = itSub->second;
					LeaveCriticalSection(&g_brokerCacheLock);

					if (cached != nullptr) {
						parentFolder = cached;
					} else {
						auto child = FindChildFolderBroker(parentFolder, seg);
						EnterCriticalSection(&g_brokerCacheLock);
						g_brokerDirCache[builtLower] = child;
						LeaveCriticalSection(&g_brokerCacheLock);
						parentFolder = child;
					}
				}
				if (nxt == std::wstring::npos) break;
				pos = nxt + 1;
			}
			EnterCriticalSection(&g_brokerCacheLock);
			g_brokerDirCache[relParentLower] = parentFolder;
			LeaveCriticalSection(&g_brokerCacheLock);
		}
	}
	return parentFolder;
}

static void* OpenUsbHandleViaBrokerOnMta(const std::wstring& winPath, unsigned long access, unsigned long share, unsigned long disp)
{
	if (winPath.empty()) return (void*)INVALID_HANDLE_VALUE;

	HANDLE_ACCESS_OPTIONS hao = HAO_READ | HAO_READ_ATTRIBUTES;
	if ((access & GENERIC_ALL) == GENERIC_ALL) {
		hao = HAO_READ | HAO_READ_ATTRIBUTES | HAO_WRITE | HAO_DELETE;
	} else if (access & GENERIC_WRITE) {
		hao = HAO_READ | HAO_READ_ATTRIBUTES | HAO_WRITE;
	}

	HANDLE_SHARING_OPTIONS hso = HSO_SHARE_READ | HSO_SHARE_WRITE | HSO_SHARE_DELETE;
	if (share == FILE_SHARE_READ) {
		hso = HSO_SHARE_READ;
	} else if (share == (FILE_SHARE_READ | FILE_SHARE_WRITE)) {
		hso = HSO_SHARE_READ | HSO_SHARE_WRITE;
	}

	HANDLE_CREATION_OPTIONS hco = HCO_OPEN_EXISTING;
	if (disp == CREATE_ALWAYS) hco = HCO_CREATE_ALWAYS;
	else if (disp == OPEN_ALWAYS) hco = HCO_OPEN_ALWAYS;
	else if (disp == CREATE_NEW) hco = HCO_CREATE_NEW;
	else if (disp == TRUNCATE_EXISTING) hco = HCO_TRUNCATE_EXISTING;

	// 1) Walk relative subdirectories from cached RemovableDevices root and use IStorageFolderHandleAccess FIRST
	std::wstring leafName;
	bool inUsbRoot = false;
	std::wstring pathLower = ToLowerWide(winPath);
	auto parentFolder = ResolveUsbParentFolderMta(winPath, leafName, inUsbRoot);

	if (inUsbRoot) {
		if (parentFolder != nullptr) {
			try {
				Microsoft::WRL::ComPtr<IUnknown> unk(reinterpret_cast<IUnknown*>(parentFolder));
				Microsoft::WRL::ComPtr<IStorageFolderHandleAccess> folderAccess;
				if (SUCCEEDED(unk.As(&folderAccess)) && folderAccess) {
					HANDLE hFile = INVALID_HANDLE_VALUE;
					if (SUCCEEDED(folderAccess->Create(leafName.c_str(), hco, hao, hso, HO_SEQUENTIAL_SCAN, nullptr, &hFile)) && hFile != INVALID_HANDLE_VALUE) {
						return (void*)hFile;
					}
					if (hso != HSO_SHARE_READ) {
						if (SUCCEEDED(folderAccess->Create(leafName.c_str(), hco, hao, HSO_SHARE_READ, HO_SEQUENTIAL_SCAN, nullptr, &hFile)) && hFile != INVALID_HANDLE_VALUE) {
							return (void*)hFile;
						}
					}
				}
			} catch (...) {}
		}

		if (disp == OPEN_EXISTING) {
			EnterCriticalSection(&g_brokerCacheLock);
			g_brokerMissingFilesLower.insert(pathLower);
			LeaveCriticalSection(&g_brokerCacheLock);
		}
		return (void*)INVALID_HANDLE_VALUE;
	}

	// 2) Fallback only if rootFolder == nullptr: StorageFile::GetFileFromPathAsync -> IStorageItemHandleAccess
	try {
		auto sf = WaitOp(Windows::Storage::StorageFile::GetFileFromPathAsync(ref new Platform::String(winPath.c_str())), 8000);
		if (sf != nullptr) {
			Microsoft::WRL::ComPtr<IUnknown> unk(reinterpret_cast<IUnknown*>(sf));
			Microsoft::WRL::ComPtr<IStorageItemHandleAccess> itemAccess;
			if (SUCCEEDED(unk.As(&itemAccess)) && itemAccess) {
				HANDLE hFile = INVALID_HANDLE_VALUE;
				if (SUCCEEDED(itemAccess->Create(hao, hso, HO_SEQUENTIAL_SCAN, nullptr, &hFile)) && hFile != INVALID_HANDLE_VALUE) {
					return (void*)hFile;
				}
			}
		}
	} catch (...) {}

	if (disp == OPEN_EXISTING) {
		EnterCriticalSection(&g_brokerCacheLock);
		g_brokerMissingFilesLower.insert(pathLower);
		LeaveCriticalSection(&g_brokerCacheLock);
	}
	return (void*)INVALID_HANDLE_VALUE;
}

static void* ResolveStorageFileForPathMta(const std::wstring& winPath)
{
	if (winPath.empty()) return nullptr;
	std::wstring leafName;
	bool inUsbRoot = false;
	auto parentFolder = ResolveUsbParentFolderMta(winPath, leafName, inUsbRoot);
	if (!inUsbRoot || parentFolder == nullptr || leafName.empty()) {
		return nullptr;
	}
	try {
		auto item = WaitOp(parentFolder->TryGetItemAsync(ref new Platform::String(leafName.c_str())), 5000);
		if (item != nullptr && item->IsOfType(Windows::Storage::StorageItemTypes::File)) {
			auto fileObj = safe_cast<Windows::Storage::StorageFile^>(item);
			IInspectable* insp = reinterpret_cast<IInspectable*>(fileObj);
			if (insp != nullptr) {
				insp->AddRef();
				return (void*)insp;
			}
		}
	} catch (...) {}
	return nullptr;
}

static void* ResolveStorageFileForPathWrapper(const wchar_t* wpath)
{
	if (!wpath || !*wpath) return nullptr;
	EnsureUsbInit();

	std::wstring winPath(wpath);
	for (auto& c : winPath) { if (c == (wchar_t)47) c = (wchar_t)92; }
	std::wstring pathLower = ToLowerWide(winPath);

	EnterCriticalSection(&g_brokerCacheLock);
	bool inUsbScope = IsUnderPrefixWideLower(pathLower, g_brokerUsbModsPathLower, false) ||
		IsUnderPrefixWideLower(pathLower, g_brokerUsbXboxPathLower, false);
	LeaveCriticalSection(&g_brokerCacheLock);
	if (!inUsbScope) {
		return nullptr;
	}

	APTTYPE aptType = APTTYPE_CURRENT;
	APTTYPEQUALIFIER aptQual = APTTYPEQUALIFIER_NONE;
	if (SUCCEEDED(CoGetApartmentType(&aptType, &aptQual)) &&
		(aptType == APTTYPE_STA || aptType == APTTYPE_MAINSTA)) {
		void* outPtr = nullptr;
		RunOnMtaFast([&]() {
			outPtr = ResolveStorageFileForPathMta(winPath);
		});
		return outPtr;
	}

	return ResolveStorageFileForPathMta(winPath);
}

static void* OpenUsbHandleViaBrokerFallback(const wchar_t* wpath, unsigned long access, unsigned long share, unsigned long disp)
{
	if (!wpath || !*wpath) return (void*)INVALID_HANDLE_VALUE;
	EnsureUsbInit();

	std::wstring winPath(wpath);
	for (auto& c : winPath) { if (c == (wchar_t)47) c = (wchar_t)92; }
	std::wstring pathLower = ToLowerWide(winPath);

	EnterCriticalSection(&g_brokerCacheLock);
	bool inUsbScope = IsUnderPrefixWideLower(pathLower, g_brokerUsbModsPathLower, false) ||
		IsUnderPrefixWideLower(pathLower, g_brokerUsbXboxPathLower, false);
	bool alreadyMissing = inUsbScope && (disp == OPEN_EXISTING) &&
		(g_brokerMissingFilesLower.find(pathLower) != g_brokerMissingFilesLower.end());
	LeaveCriticalSection(&g_brokerCacheLock);
	if (!inUsbScope || alreadyMissing) {
		return (void*)INVALID_HANDLE_VALUE;
	}

	APTTYPE aptType = APTTYPE_CURRENT;
	APTTYPEQUALIFIER aptQual = APTTYPEQUALIFIER_NONE;
	if (SUCCEEDED(CoGetApartmentType(&aptType, &aptQual)) &&
		(aptType == APTTYPE_STA || aptType == APTTYPE_MAINSTA)) {
		void* outHandle = (void*)INVALID_HANDLE_VALUE;
		RunOnMtaFast([&]() {
			outHandle = OpenUsbHandleViaBrokerOnMta(winPath, access, share, disp);
		});
		return outHandle;
	}

	return OpenUsbHandleViaBrokerOnMta(winPath, access, share, disp);
}

static void RegisterUsbFolderPermissions(
	Windows::Storage::StorageFolder^ drv,
	Windows::Storage::StorageFolder^ xboxFolder,
	Windows::Storage::StorageFolder^ modsFolder)
{
	try {
		auto fal = Windows::Storage::AccessCache::StorageApplicationPermissions::FutureAccessList;
		if (fal != nullptr) {
			if (drv != nullptr) fal->AddOrReplace(L"PsychUsbDrive", drv);
			if (xboxFolder != nullptr) fal->AddOrReplace(L"PsychUsbXbox", xboxFolder);
			if (modsFolder != nullptr) fal->AddOrReplace(L"PsychUsbMods", modsFolder);
		}
	} catch (...) {}

	EnterCriticalSection(&g_brokerCacheLock);
	g_brokerUsbXboxFolder = xboxFolder;
	g_brokerUsbModsFolder = modsFolder;
	g_brokerUsbXboxPathLower.clear();
	g_brokerUsbModsPathLower.clear();
	g_brokerDirCache.clear();
	g_brokerMissingFilesLower.clear();
	g_brokerMissingDirsLower.clear();
	if (xboxFolder != nullptr && xboxFolder->Path != nullptr) {
		std::wstring p = xboxFolder->Path->Data();
		while (p.size() > 3 && p.back() == (wchar_t)92) p.pop_back();
		g_brokerUsbXboxPathLower = ToLowerWide(p);
	}
	if (modsFolder != nullptr && modsFolder->Path != nullptr) {
		std::wstring p = modsFolder->Path->Data();
		while (p.size() > 3 && p.back() == (wchar_t)92) p.pop_back();
		g_brokerUsbModsPathLower = ToLowerWide(p);
	}
	LeaveCriticalSection(&g_brokerCacheLock);
}

static bool ProbeBrokerFolderReadable(Windows::Storage::StorageFolder^ modsFolder)
{
	if (modsFolder == nullptr) return false;
	try {
		Microsoft::WRL::ComPtr<IUnknown> unk(reinterpret_cast<IUnknown*>(modsFolder));
		Microsoft::WRL::ComPtr<IStorageFolderHandleAccess> folderAccess;
		if (SUCCEEDED(unk.As(&folderAccess)) && folderAccess) {
			return true;
		}
	} catch (...) {}
	return false;
}

static void IndexModMetadataDirsLocal(const std::wstring& modDirWin32, std::vector<LocalIndexItem>& batch)
{
	std::vector<std::wstring> subDirs;
	CollectDirOneLevelLocal(modDirWin32, batch, &subDirs);

	for (const auto& sd : subDirs) {
		size_t pos = sd.find_last_of((wchar_t)92);
		std::wstring leaf = (pos == std::wstring::npos) ? sd : sd.substr(pos + 1);
		std::wstring lower = ToLowerWide(leaf);
		if (lower == L"weeks" || lower == L"data" || lower == L"fonts") {
			CollectDirOneLevelLocal(sd, batch, nullptr);
		} else if (lower == L"images") {
			CollectDirOneLevelLocal(sd + std::wstring(1, (wchar_t)92) + L"icons", batch, nullptr);
		}
	}
}

static void IndexDirectUsbModsFast(const std::wstring& usbModsWin32, bool& outHasLooseRoot)
{
	outHasLooseRoot = false;
	std::vector<LocalIndexItem> rootBatch;
	std::vector<std::wstring> topDirs;
	CollectDirOneLevelLocal(usbModsWin32, rootBatch, &topDirs);

	std::vector<std::wstring> modFolders;
	for (const auto& td : topDirs) {
		size_t pos = td.find_last_of((wchar_t)92);
		std::wstring leaf = (pos == std::wstring::npos) ? td : td.substr(pos + 1);
		std::wstring lower = ToLowerWide(leaf);
		if (IsReservedModSubfolder(lower)) {
			outHasLooseRoot = true;
			if (lower == L"weeks" || lower == L"data" || lower == L"fonts") {
				CollectDirOneLevelLocal(td, rootBatch, nullptr);
			} else if (lower == L"images") {
				CollectDirOneLevelLocal(td + std::wstring(1, (wchar_t)92) + L"icons", rootBatch, nullptr);
			}
		} else {
			modFolders.push_back(td);
		}
	}
	FlushLocalIndexBatch(rootBatch);

	const size_t modCount = modFolders.size();
	InterlockedExchange(&g_syncTotalFiles, (LONG)modCount);
	if (modCount == 0) {
		return;
	}

	const size_t workerCount = (modCount < 8u) ? modCount : 8u;
	std::atomic<size_t> nextModIdx(0);
	std::vector<std::thread> workers;
	workers.reserve(workerCount);
	for (size_t w = 0; w < workerCount; ++w) {
		workers.emplace_back([&]() {
			for (;;) {
				const size_t idx = nextModIdx.fetch_add(1);
				if (idx >= modCount) break;
				const std::wstring& modDir = modFolders[idx];
				size_t pos = modDir.find_last_of((wchar_t)92);
				std::wstring modLeaf = (pos == std::wstring::npos) ? modDir : modDir.substr(pos + 1);
				SetCurrentModLabel(WideToUtf8(modLeaf));

				std::vector<LocalIndexItem> localBatch;
				localBatch.reserve(96);
				IndexModMetadataDirsLocal(modDir, localBatch);
				FlushLocalIndexBatch(localBatch);
				InterlockedIncrement(&g_syncDoneFiles);
			}
		});
	}
	for (auto& th : workers) th.join();
}

static void StartAsyncUsbSync()
{
	EnsureUsbInit();
	if (InterlockedCompareExchange(&g_syncState, 1, 0) == 1) {
		return;
	}
	InterlockedExchange(&g_syncState, 1);
	InterlockedExchange(&g_scanActive, 1);
	InterlockedExchange(&g_syncFoundMods, 0);
	InterlockedExchange(&g_syncTotalFiles, 0);
	InterlockedExchange(&g_syncDoneFiles, 0);
	SetCurrentModLabel("");

	std::thread([]() {
		RoInitialize(RO_INIT_MULTITHREADED);

		EnterCriticalSection(&g_usbLock);
		ResetUsbSessionTrackingLocked();
		g_resolvedRoot = "Z:/xbox_usb_not_connected/xbox/";
		LeaveCriticalSection(&g_usbLock);

		try {
			std::wstring sep(1, (wchar_t)92);

			// 1. Discover USB via KnownFolders::RemovableDevices first (skip slow FutureAccessList loop unless empty)
			std::wstring directUsbModsDir;
			Windows::Storage::StorageFolder^ fallbackBrokerModsFolder = nullptr;
			auto tryDiscoverRemovable = [&]() {
				try {
					auto rem = Windows::Storage::KnownFolders::RemovableDevices;
					if (rem != nullptr) {
						auto drives = WaitOp(rem->GetFoldersAsync(), 8000);
						if (drives != nullptr) {
							for (unsigned int i = 0; i < drives->Size; ++i) {
								auto drv = drives->GetAt(i);
								if (drv == nullptr) continue;

								auto xboxItem = WaitOp(drv->TryGetItemAsync(L"xbox"), 6000);
								if (xboxItem == nullptr || !xboxItem->IsOfType(Windows::Storage::StorageItemTypes::Folder))
									continue;

								auto xboxFolder = safe_cast<Windows::Storage::StorageFolder^>(xboxItem);
								auto modsItem = WaitOp(xboxFolder->TryGetItemAsync(L"mods"), 6000);
								if (modsItem == nullptr || !modsItem->IsOfType(Windows::Storage::StorageItemTypes::Folder))
									continue;

								auto modsFolder = safe_cast<Windows::Storage::StorageFolder^>(modsItem);
								RegisterUsbFolderPermissions(drv, xboxFolder, modsFolder);

								if (modsFolder->Path != nullptr && modsFolder->Path->Length() > 0) {
									std::wstring candidatePath = modsFolder->Path->Data();
									while (candidatePath.size() > 3 && candidatePath.back() == (wchar_t)92) candidatePath.pop_back();
									if (HasAnySubdirWin32(candidatePath) || ProbeBrokerFolderReadable(modsFolder)) {
										directUsbModsDir = candidatePath;
										return;
									}
								}

								auto topFoldersOp = modsFolder->GetFoldersAsync();
								auto topFilesOp = modsFolder->GetFilesAsync();
								auto topFolders = WaitOp(topFoldersOp, 10000);
								auto topFiles = WaitOp(topFilesOp, 10000);
								bool hasAny = (topFolders != nullptr && topFolders->Size > 0) || (topFiles != nullptr && topFiles->Size > 0);
								if (hasAny) {
									fallbackBrokerModsFolder = modsFolder;
									return;
								}
							}
						}
					}
				} catch (...) {}
			};

			tryDiscoverRemovable();

			if (directUsbModsDir.empty() && fallbackBrokerModsFolder == nullptr) {
				try {
					auto fal = Windows::Storage::AccessCache::StorageApplicationPermissions::FutureAccessList;
					if (fal != nullptr) {
						auto entries = fal->Entries;
						for (unsigned int ei = 0; ei < entries->Size; ++ei) {
							try {
								WaitOp(fal->GetItemAsync(entries->GetAt(ei).Token), 600);
							} catch (...) {}
						}
					}
				} catch (...) {}
				tryDiscoverRemovable();
			}

			// 2. Drive-letter Direct-USB FromApp fallback (e.g. D:/xbox/mods or E:/xbox/mods)
			if (directUsbModsDir.empty()) {
				const wchar_t driveOrder[] = L"DEFGHIJKMNOPQRSUVWYZ";
				for (size_t di = 0; driveOrder[di] != 0; ++di) {
					std::wstring candidate = std::wstring(1, driveOrder[di]) + L":" + sep + L"xbox" + sep + L"mods";
					if (HasAnySubdirWin32(candidate)) {
						directUsbModsDir = candidate;
						break;
					}
				}
			}

			if (!directUsbModsDir.empty()) {
				// DIRECT-USB MODE (g_usbMode = 3): Read mods straight off USB at PC/Mobile speed with ZERO file copying!
				InterlockedExchange(&g_syncFoundMods, 1);

				size_t lastSep = directUsbModsDir.find_last_of((wchar_t)92);
				std::wstring directUsbXboxDir = (lastSep != std::wstring::npos) ? directUsbModsDir.substr(0, lastSep) : directUsbModsDir;

				EnterCriticalSection(&g_usbLock);
				g_usbMode = 3;
				g_usbSrcModsWin32 = directUsbModsDir;
				LeaveCriticalSection(&g_usbLock);

				PublishActiveCacheDirs(directUsbXboxDir, directUsbModsDir);

				bool hasLooseRoot = false;
				IndexDirectUsbModsFast(directUsbModsDir, hasLooseRoot);

				EnterCriticalSection(&g_usbLock);
				g_hasLooseRootMod = hasLooseRoot;
				LeaveCriticalSection(&g_usbLock);

				SetUsbKeepAliveMode(1);

				// Clean up any leftover SSD cache from older builds asynchronously in background
				std::thread([]() {
					ClearUsbCacheInternal();
				}).detach();
			} else if (fallbackBrokerModsFolder != nullptr) {
				// Fallback Broker SSD cache mode only for virtual non-filesystem MTP devices
				ClearUsbCacheInternal();
				auto cacheRoot = Windows::Storage::ApplicationData::Current->LocalCacheFolder;
				if (cacheRoot != nullptr) {
					InterlockedExchange(&g_syncFoundMods, 1);
					auto usbRoot = WaitOp(cacheRoot->CreateFolderAsync(L"usb_mods", Windows::Storage::CreationCollisionOption::OpenIfExists));
					auto dstXbox = WaitOp(usbRoot->CreateFolderAsync(L"xbox", Windows::Storage::CreationCollisionOption::OpenIfExists));
					auto dstMods = WaitOp(dstXbox->CreateFolderAsync(L"mods", Windows::Storage::CreationCollisionOption::OpenIfExists));
					if (dstXbox != nullptr && dstMods != nullptr && dstXbox->Path != nullptr && dstMods->Path != nullptr) {
						PublishActiveCacheDirs(dstXbox->Path->Data(), dstMods->Path->Data());

						bool hasLooseRoot = false;
						RunBrokerStreamingPipeline([&](const AddBrokerJobFn& enqueue) {
							StreamStage1AllModsBroker(fallbackBrokerModsFolder, dstMods, hasLooseRoot, enqueue);
						});

						EnterCriticalSection(&g_usbLock);
						g_usbMode = 2;
						if (g_brokerRefs != nullptr) delete g_brokerRefs;
						g_brokerRefs = new BrokerRefs{ fallbackBrokerModsFolder, dstMods };
						g_hasLooseRootMod = hasLooseRoot;
						if (!hasLooseRoot) g_fullySyncedMods.insert(L"__root__");
						LeaveCriticalSection(&g_usbLock);
					}
				}
			}
		} catch (...) {}

		InterlockedExchange(&g_scanActive, 0);
		InterlockedExchange(&g_syncState, 2);
	}).detach();
}

// ============================================================================
// ENTRYPOINT 2: Streaming Song & Mod Asset Sync (Psych LoadingState + Preview)
// ============================================================================

static bool NeedsSongModSync(const char* modsJoinedUtf8, const char* songsJoinedUtf8, bool onlyAudio)
{
	EnsureUsbInit();
	std::vector<std::wstring> reqMods = SplitLinesWide(modsJoinedUtf8);
	std::vector<std::wstring> reqSongs = SplitLinesWide(songsJoinedUtf8);

	EnterCriticalSection(&g_usbLock);
	if (g_usbMode == 0 || g_usbMode == 3) {
		LeaveCriticalSection(&g_usbLock);
		return false;
	}
	if (g_hasLooseRootMod) {
		reqMods.insert(reqMods.begin(), L"__root__");
	}
	std::wstring dstModsRoot = g_dstModsWin32;

	bool needed = false;
	for (const auto& m : reqMods) {
		std::wstring ml = ToLowerWide(m);
		std::wstring modDst = (ml == L"__root__") ? dstModsRoot : FindChildDirWin32(dstModsRoot, m);
		if (modDst.empty()) continue;

		if (reqSongs.empty() && !onlyAudio) {
			std::wstring fallbackKey = ml + L"|__default__";
			if (g_syncedSongAssets.find(fallbackKey) == g_syncedSongAssets.end()) {
				needed = true;
				break;
			}
		}

		for (const auto& s : reqSongs) {
			std::wstring sk = NormalizeSongKey(s);
			if (sk.empty()) continue;
			std::wstring songKey = ml + L"|" + sk;
			if (!onlyAudio) {
				if (g_syncedSongAssets.find(songKey) == g_syncedSongAssets.end()) {
					needed = true;
					break;
				}
			} else if (g_syncedSongs.find(songKey) == g_syncedSongs.end()) {
				if (HasCachedSongSkeletonDir(modDst, s)) {
					needed = true;
					break;
				} else {
					g_syncedSongs.insert(songKey);
				}
			}
		}
		if (needed) break;
	}
	LeaveCriticalSection(&g_usbLock);
	return needed;
}

static void ExecuteScopedModAndSongSync(
	const std::vector<std::wstring>& rawMods,
	const std::vector<std::wstring>& reqSongs,
	const std::vector<std::wstring>& assetSpecs,
	bool onlyAudio)
{
	int mode = 0;
	std::wstring srcWin32;
	std::wstring dstWin32;
	Windows::Storage::StorageFolder^ brokerSrc = nullptr;
	Windows::Storage::StorageFolder^ brokerDst = nullptr;
	std::vector<std::wstring> targetMods = rawMods;

	EnterCriticalSection(&g_usbLock);
	mode = g_usbMode;
	srcWin32 = g_usbSrcModsWin32;
	dstWin32 = g_dstModsWin32;
	if (g_brokerRefs != nullptr) {
		brokerSrc = g_brokerRefs->srcMods;
		brokerDst = g_brokerRefs->dstMods;
	}
	if (g_hasLooseRootMod) {
		targetMods.insert(targetMods.begin(), L"__root__");
	}
	LeaveCriticalSection(&g_usbLock);

	std::unordered_map<std::wstring, std::vector<LeafRule>> groupedRules;
	if (!onlyAudio && !assetSpecs.empty()) {
		groupedRules = BuildGroupedSongRules(assetSpecs);
	}

	if (mode == 1 && !srcWin32.empty() && !dstWin32.empty()) {
		RunWin32StreamingPipeline([&](const AddWin32JobFn& enqueue) {
			for (size_t i = 0; i < targetMods.size(); ++i) {
				const std::wstring& mod = targetMods[i];
				std::wstring ml = ToLowerWide(mod);
				bool isRoot = (ml == L"__root__");
				std::string modLabel = isRoot ? "mods" : WideToUtf8(mod);
				SetCurrentModLabel(modLabel);

				std::wstring modSrc = isRoot ? srcWin32 : FindChildDirWin32(srcWin32, mod);
				if (modSrc.empty()) continue;

				size_t pos = modSrc.find_last_of((wchar_t)92);
				std::wstring leaf = isRoot ? std::wstring() : ((pos == std::wstring::npos) ? mod : modSrc.substr(pos + 1));
				std::wstring sep(1, (wchar_t)92);
				std::wstring modDst = isRoot ? dstWin32 : (dstWin32 + sep + leaf);
				CreateDirAnyW(modDst.c_str());
				RecordDiscoveredPath(true, modDst);

				if (!onlyAudio && !groupedRules.empty()) {
					StreamWin32SurgicalModAssets(modSrc, modDst, modLabel, isRoot, groupedRules, enqueue);
				}
				if (!reqSongs.empty()) {
					StreamWin32SongAudioOnly(modSrc, modDst, modLabel, reqSongs, enqueue);
				}
			}
		});
	} else if (mode == 2 && brokerSrc != nullptr && brokerDst != nullptr) {
		RunBrokerStreamingPipeline([&](const AddBrokerJobFn& enqueue) {
			for (size_t i = 0; i < targetMods.size(); ++i) {
				const std::wstring& mod = targetMods[i];
				std::wstring ml = ToLowerWide(mod);
				bool isRoot = (ml == L"__root__");
				std::string modLabel = isRoot ? "mods" : WideToUtf8(mod);
				SetCurrentModLabel(modLabel);

				Windows::Storage::StorageFolder^ mSrc = isRoot ? brokerSrc : FindChildFolderBroker(brokerSrc, mod);
				if (mSrc == nullptr) continue;

				Windows::Storage::StorageFolder^ mDst = isRoot
					? brokerDst
					: WaitOp(brokerDst->CreateFolderAsync(mSrc->Name, Windows::Storage::CreationCollisionOption::OpenIfExists), 15000);
				if (mDst == nullptr) continue;
				RecordBrokerFolder(mDst);

				if (!onlyAudio && !groupedRules.empty()) {
					StreamBrokerSurgicalModAssets(mSrc, mDst, modLabel, isRoot, groupedRules, enqueue);
				}
				if (!reqSongs.empty()) {
					StreamBrokerSongAudioOnly(mSrc, mDst, modLabel, reqSongs, enqueue);
				}
			}
		});
	}

	EnterCriticalSection(&g_usbLock);
	for (const auto& m : targetMods) {
		std::wstring ml = ToLowerWide(m);
		if (reqSongs.empty() && !onlyAudio) {
			g_syncedSongAssets.insert(ml + L"|__default__");
		}
		for (const auto& s : reqSongs) {
			std::wstring sk = NormalizeSongKey(s);
			if (!sk.empty()) {
				std::wstring key = ml + L"|" + sk;
				g_syncedSongs.insert(key);
				if (!onlyAudio) {
					g_syncedSongAssets.insert(key);
				}
			}
		}
	}
	LeaveCriticalSection(&g_usbLock);
}

static void StartAsyncSongModSync(const char* modsJoinedUtf8, const char* songsJoinedUtf8, const char* assetsJoinedUtf8)
{
	EnsureUsbInit();
	while (InterlockedCompareExchange(&g_syncState, 0, 0) == 1) {
		Sleep(5);
	}
	InterlockedExchange(&g_syncState, 1);
	InterlockedExchange(&g_scanActive, 1);
	InterlockedExchange(&g_syncTotalFiles, 0);
	InterlockedExchange(&g_syncDoneFiles, 0);
	SetCurrentModLabel("");

	std::vector<std::wstring> modsVec = SplitLinesWide(modsJoinedUtf8);
	std::vector<std::wstring> songsVec = SplitLinesWide(songsJoinedUtf8);
	std::vector<std::wstring> assetsVec = SplitLinesWide(assetsJoinedUtf8);

	std::thread([modsVec, songsVec, assetsVec]() {
		try {
			ExecuteScopedModAndSongSync(modsVec, songsVec, assetsVec, false);
		} catch (...) {}
		InterlockedExchange(&g_scanActive, 0);
		InterlockedExchange(&g_syncState, 2);
	}).detach();
}

static void SyncSongAudioBlocking(const char* modsJoinedUtf8, const char* songsJoinedUtf8)
{
	EnsureUsbInit();
	if (!NeedsSongModSync(modsJoinedUtf8, songsJoinedUtf8, true)) {
		return;
	}
	while (InterlockedCompareExchange(&g_syncState, 0, 0) == 1) {
		Sleep(5);
	}
	InterlockedExchange(&g_syncState, 1);
	InterlockedExchange(&g_scanActive, 1);
	InterlockedExchange(&g_syncTotalFiles, 0);
	InterlockedExchange(&g_syncDoneFiles, 0);

	std::vector<std::wstring> modsVec = SplitLinesWide(modsJoinedUtf8);
	std::vector<std::wstring> songsVec = SplitLinesWide(songsJoinedUtf8);
	std::vector<std::wstring> emptyAssets;
	try {
		ExecuteScopedModAndSongSync(modsVec, songsVec, emptyAssets, true);
	} catch (...) {}
	InterlockedExchange(&g_scanActive, 0);
	InterlockedExchange(&g_syncState, 2);
}

// On-demand single-asset fallback if a Lua/HScript dynamically computes an asset path at runtime!
static bool TrySyncSingleModAssetBlocking(const char* modsJoinedUtf8, const char* relKeyUtf8)
{
	EnsureUsbInit();
	if (!relKeyUtf8 || !*relKeyUtf8) return false;

	std::wstring relNorm = NormalizeSlashWide(Utf8ToWide(relKeyUtf8));
	while (!relNorm.empty() && relNorm.front() == (wchar_t)47) relNorm.erase(0, 1);
	if (relNorm.empty()) return false;

	std::wstring relLower = ToLowerWide(relNorm);
	size_t firstSlash = relLower.find((wchar_t)47);
	if (firstSlash == std::wstring::npos || firstSlash == 0) return false;

	std::wstring topSeg = relLower.substr(0, firstSlash);
	if (!IsReservedModSubfolder(topSeg)) return false;

	size_t lastSlash = relLower.find_last_of((wchar_t)47);
	if (lastSlash == std::wstring::npos || lastSlash + 1 >= relLower.size()) return false;
	std::wstring parentRelLower = relLower.substr(0, lastSlash);
	std::wstring fileLower = relLower.substr(lastSlash + 1);
	std::wstring stemLower = StripExtensionLower(fileLower);
	bool syncAtlasSiblings = EndsWithLower(fileLower, L".png") || EndsWithLower(fileLower, L".xml") || EndsWithLower(fileLower, L".json");

	int mode = 0;
	std::wstring srcWin32;
	std::wstring dstWin32;
	Windows::Storage::StorageFolder^ brokerSrc = nullptr;
	Windows::Storage::StorageFolder^ brokerDst = nullptr;
	std::vector<std::wstring> rawMods = SplitLinesWide(modsJoinedUtf8);
	std::vector<std::wstring> modsToProbe;

	EnterCriticalSection(&g_usbLock);
	mode = g_usbMode;
	if (mode == 0) {
		LeaveCriticalSection(&g_usbLock);
		return false;
	}
	srcWin32 = g_usbSrcModsWin32;
	dstWin32 = g_dstModsWin32;
	if (g_brokerRefs != nullptr) {
		brokerSrc = g_brokerRefs->srcMods;
		brokerDst = g_brokerRefs->dstMods;
	}
	if (g_hasLooseRootMod) {
		rawMods.push_back(L"__root__");
	}
	for (const auto& m : rawMods) {
		std::wstring ml = ToLowerWide(m);
		std::wstring pkey = ml + L"|" + (syncAtlasSiblings ? (parentRelLower + L"/" + stemLower + L".*") : relLower);
		if (g_onDemandProbedLower.insert(pkey).second) {
			modsToProbe.push_back(m);
		}
	}
	LeaveCriticalSection(&g_usbLock);

	if (modsToProbe.empty()) return false;

	bool copiedAny = false;
	std::wstring sep(1, (wchar_t)92);

	if (mode == 1 && !srcWin32.empty() && !dstWin32.empty()) {
		for (const auto& mod : modsToProbe) {
			std::wstring ml = ToLowerWide(mod);
			bool isRoot = (ml == L"__root__");
			std::wstring modSrc = isRoot ? srcWin32 : FindChildDirWin32(srcWin32, mod);
			if (modSrc.empty()) continue;

			size_t pos = modSrc.find_last_of((wchar_t)92);
			std::wstring leaf = isRoot ? std::wstring() : ((pos == std::wstring::npos) ? mod : modSrc.substr(pos + 1));
			std::wstring modDst = isRoot ? dstWin32 : (dstWin32 + sep + leaf);

			std::unordered_map<std::wstring, std::pair<std::wstring, std::wstring>> dirCache;
			std::wstring parentSrc, parentDst;
			if (!ResolveRelDirPairWin32(modSrc, modDst, parentRelLower, isRoot, dirCache, parentSrc, parentDst)) {
				continue;
			}

			std::wstring pattern = parentSrc + sep + (wchar_t)42;
			WIN32_FIND_DATAW fd = {};
			HANDLE h = OpenFindFirstAnyW(pattern.c_str(), &fd, 0);
			if (h == INVALID_HANDLE_VALUE) continue;

			do {
				if (IsDotEntry(fd.cFileName)) continue;
				if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) continue;
				std::wstring nLower = ToLowerWide(fd.cFileName);
				bool match = (nLower == fileLower) || (syncAtlasSiblings && StripExtensionLower(nLower) == stemLower);
				if (match) {
					std::wstring cSrc = parentSrc + sep + fd.cFileName;
					std::wstring cDst = parentDst + sep + fd.cFileName;
					if (!LocalFileAlreadyCached(cDst)) {
						CopyFileAnyW(cSrc.c_str(), cDst.c_str());
						SetFileAttributesW(cDst.c_str(), FILE_ATTRIBUTE_NORMAL);
					}
					RecordDiscoveredPath(false, cDst);
					copiedAny = true;
				}
			} while (FindNextFileW(h, &fd));
			FindClose(h);
			if (copiedAny) break;
		}
	} else if (mode == 2 && brokerSrc != nullptr && brokerDst != nullptr) {
		for (const auto& mod : modsToProbe) {
			std::wstring ml = ToLowerWide(mod);
			bool isRoot = (ml == L"__root__");
			Windows::Storage::StorageFolder^ mSrc = isRoot ? brokerSrc : FindChildFolderBroker(brokerSrc, mod);
			if (mSrc == nullptr) continue;

			Windows::Storage::StorageFolder^ mDst = isRoot
				? brokerDst
				: WaitOp(brokerDst->CreateFolderAsync(mSrc->Name, Windows::Storage::CreationCollisionOption::OpenIfExists), 10000);
			if (mDst == nullptr) continue;
			RecordBrokerFolder(mDst);

			std::vector<BrokerDirCacheEntry> dirCache;
			Windows::Storage::StorageFolder^ parentSrc = nullptr;
			Windows::Storage::StorageFolder^ parentDst = nullptr;
			if (!ResolveRelDirPairBroker(mSrc, mDst, parentRelLower, isRoot, dirCache, parentSrc, parentDst)) {
				continue;
			}

			try {
				auto files = WaitOp(parentSrc->GetFilesAsync(), 15000);
				if (files != nullptr) {
					unsigned int fc = files->Size;
					for (unsigned int i = 0; i < fc; ++i) {
						auto f = files->GetAt(i);
						if (f == nullptr || f->Name == nullptr) continue;
						std::wstring nLower = ToLowerWide(f->Name->Data());
						bool match = (nLower == fileLower) || (syncAtlasSiblings && StripExtensionLower(nLower) == stemLower);
						if (match) {
							WaitOp(f->CopyAsync(parentDst, f->Name, Windows::Storage::NameCollisionOption::ReplaceExisting), 20000);
							if (parentDst->Path != nullptr && parentDst->Path->Length() > 0) {
								std::wstring cDst = std::wstring(parentDst->Path->Data()) + sep + f->Name->Data();
								RecordDiscoveredPath(false, cDst);
							}
							copiedAny = true;
						}
					}
				}
			} catch (...) {}
			if (copiedAny) break;
		}
	}

	return copiedAny;
}

static std::string GetResolvedRoot()
{
	EnsureUsbInit();
	EnterCriticalSection(&g_usbLock);
	std::string r = g_resolvedRoot;
	LeaveCriticalSection(&g_usbLock);
	return r;
}

static std::string GetCurrentModLabel()
{
	EnsureUsbInit();
	EnterCriticalSection(&g_usbLock);
	std::string s = g_currentModName;
	LeaveCriticalSection(&g_usbLock);
	return s;
}

static bool IsDirectUsbMode()
{
	EnsureUsbInit();
	EnterCriticalSection(&g_usbLock);
	bool direct = (g_usbMode == 3);
	LeaveCriticalSection(&g_usbLock);
	return direct;
}

static void PreindexModRootsParallel(const char* rootsJoinedUtf8)
{
	EnsureUsbInit();
	if (!rootsJoinedUtf8 || !*rootsJoinedUtf8) return;
	std::vector<std::wstring> rawRoots = SplitLinesWide(rootsJoinedUtf8);
	if (rawRoots.empty()) return;

	static const wchar_t* kAssetSubDirs[12] = {
		L"images", L"sounds", L"music", L"songs",
		L"scripts", L"stages", L"shaders", L"videos",
		L"custom_events", L"custom_notetypes", L"data", L"fonts"
	};

	std::wstring sep(1, (wchar_t)92);
	struct IndexJob {
		std::wstring dir;
		int depth;
	};
	std::deque<IndexJob> queue;
	std::vector<LocalIndexItem> rootDiscoverBatch;

	for (auto& r : rawRoots) {
		for (auto& c : r) { if (c == (wchar_t)47) c = (wchar_t)92; }
		while (r.size() > 3 && r.back() == (wchar_t)92) r.pop_back();
		if (r.empty()) continue;

		WIN32_FILE_ATTRIBUTE_DATA rFad = {};
		if (!GetAttrsAnyW(r.c_str(), &rFad) || (rFad.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
			continue;
		}
		rootDiscoverBatch.push_back({ (char)68, NormalizeSlashWide(r) });

		for (int si = 0; si < 12; ++si) {
			std::wstring subDir = r + sep + kAssetSubDirs[si];
			WIN32_FILE_ATTRIBUTE_DATA sFad = {};
			if (GetAttrsAnyW(subDir.c_str(), &sFad) && (sFad.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
				queue.push_back({ subDir, 0 });
			}
		}
	}
	FlushLocalIndexBatch(rootDiscoverBatch);

	if (queue.empty()) return;

	CRITICAL_SECTION qCs;
	InitializeCriticalSection(&qCs);

	const size_t kWorkers = 2u;
	std::vector<std::thread> workers;
	workers.reserve(kWorkers);
	for (size_t w = 0; w < kWorkers; ++w) {
		workers.emplace_back([&]() {
			RoInitialize(RO_INIT_MULTITHREADED);
			std::vector<LocalIndexItem> localBatch;
			localBatch.reserve(64);
			for (;;) {
				IndexJob job;
				EnterCriticalSection(&qCs);
				if (queue.empty()) {
					LeaveCriticalSection(&qCs);
					break;
				}
				job = std::move(queue.front());
				queue.pop_front();
				LeaveCriticalSection(&qCs);

				std::wstring normLower = ToLowerWide(NormalizeSlashWide(job.dir));
				bool alreadyIndexed = false;
				EnterCriticalSection(&g_usbLock);
				alreadyIndexed = (g_recordedIndexedDirsLower.find(normLower) != g_recordedIndexedDirsLower.end());
				LeaveCriticalSection(&g_usbLock);
				if (alreadyIndexed) continue;

				localBatch.clear();
				std::vector<std::wstring> childDirs;
				CollectDirOneLevelLocal(job.dir, localBatch, (job.depth < 4) ? &childDirs : nullptr);
				FlushLocalIndexBatch(localBatch);

				if (job.depth < 4 && !childDirs.empty()) {
					EnterCriticalSection(&qCs);
					for (const auto& cd : childDirs) {
						queue.push_back({ cd, job.depth + 1 });
					}
					LeaveCriticalSection(&qCs);
				}
			}
		});
	}
	for (auto& th : workers) th.join();
	DeleteCriticalSection(&qCs);
}

} // namespace psych_uwp_usb

extern "C" void* PsychUwpResolveStorageFileForPath(const wchar_t* wpath)
{
	return psych_uwp_usb::ResolveStorageFileForPathWrapper(wpath);
}
')
#end
/**
 * A storage class for mobile and Xbox Series UWP.
 * @author Karim Akra and Homura Akemi (HomuHomu833)
 */
class StorageUtil
{
	#if sys
	public static function getStorageDirectory():String
		return #if winrt haxe.io.Path.addTrailingSlash(lime.system.System.applicationStorageDirectory) #else Sys.getCwd() #end;

	public static function saveContent(fileName:String, fileData:String, ?alert:Bool = true):Void
	{
		final folder:String = StorageUtil.getStorageDirectory() + 'saves/';
		try
		{
			if (!FileSystem.exists(folder))
				FileSystem.createDirectory(folder);

			File.saveContent('$folder/$fileName', fileData);
			if (alert)
				CoolUtil.showPopUp(Language.getPhrase('file_save_success', '{1} has been saved.', [fileName]), Language.getPhrase('mobile_success', "Success!"));
		}
		catch (e:Dynamic)
			if (alert)
				CoolUtil.showPopUp(Language.getPhrase('file_save_fail', '{1} couldn\'t be saved.\n({2})', [fileName, e.message]), Language.getPhrase('mobile_error', "Error!"));
			else
				trace('$fileName couldn\'t be saved. (${e.message})');
	}

	#if winrt
	private static var _cachedXboxRoot:String = null;
	private static var _usbSessionFinalized:Bool = false;

	public static function startInitialUSBModsLoad():Void
	{
		_cachedXboxRoot = null;
		_usbSessionFinalized = false;
		untyped __cpp__('psych_uwp_usb::StartAsyncUsbSync()');
	}

	public static function markUSBModsFinalized():Void
	{
		_usbSessionFinalized = true;
	}

	public static function pollBackgroundUSBModsReady():Bool
	{
		if (_usbSessionFinalized)
			return true;

		backend.Paths.drainPendingModRamEntries();
		if (getUSBLoadState() == 2)
		{
			_usbSessionFinalized = true;
			finalizeUSBModsSession();
			backend.Paths.finalizeModRamCache();
			backend.Mods.reloadModListOnce();
			backend.Mods.pushGlobalMods();
			backend.Mods.loadTopMod();
			backend.Language.reloadPhrases();
			backend.WeekData.prewarmWeekFilesAsync();
			return true;
		}
		return false;
	}

	public static function ensureUSBModsReadyBlocking(maxWaitMs:Int = 4000):Void
	{
		if (pollBackgroundUSBModsReady())
			return;

		if (getUSBLoadState() == 0)
			startInitialUSBModsLoad();

		final deadline:Float = haxe.Timer.stamp() + (maxWaitMs / 1000.0);
		while (!pollBackgroundUSBModsReady())
		{
			if (haxe.Timer.stamp() >= deadline)
				break;
			Sys.sleep(0.01);
		}
	}

	public static function needsSongModSync(mods:Array<String>, songs:Array<String>, onlyAudio:Bool = false):Bool
	{
		final modsJoined:String = (mods != null) ? mods.join('\n') : '';
		final songsJoined:String = (songs != null) ? songs.join('\n') : '';
		return untyped __cpp__('psych_uwp_usb::NeedsSongModSync({0}.utf8_str(), {1}.utf8_str(), {2})', modsJoined, songsJoined, onlyAudio);
	}

	public static function startSongModSync(mods:Array<String>, songs:Array<String>, ?assetTargets:Array<String>):Void
	{
		final modsJoined:String = (mods != null) ? mods.join('\n') : '';
		final songsJoined:String = (songs != null) ? songs.join('\n') : '';
		final assetsJoined:String = (assetTargets != null) ? assetTargets.join('\n') : '';
		untyped __cpp__('psych_uwp_usb::StartAsyncSongModSync({0}.utf8_str(), {1}.utf8_str(), {2}.utf8_str())', modsJoined, songsJoined, assetsJoined);
	}

	public static function trySyncModRelativeFileOnDemand(relKey:String):Bool
	{
		if (relKey == null || relKey.length == 0)
			return false;
		var modsList:Array<String> = [];
		if (backend.Mods.currentModDirectory != null && backend.Mods.currentModDirectory.trim().length > 0)
			modsList.push(backend.Mods.currentModDirectory.trim());
		for (gm in backend.Mods.getGlobalMods())
			if (gm != null && gm.trim().length > 0 && !modsList.contains(gm.trim()))
				modsList.push(gm.trim());

		final modsJoined:String = modsList.join('\n');
		final synced:Bool = untyped __cpp__('psych_uwp_usb::TrySyncSingleModAssetBlocking({0}.utf8_str(), {1}.utf8_str())', modsJoined, relKey);
		if (synced)
			backend.Paths.drainPendingModRamEntries();
		return synced;
	}

	public static function ensureSongAudioSyncedBlocking(modFolder:String, songs:Array<String>):Void
	{
		var modsList:Array<String> = [];
		if (modFolder != null && modFolder.trim().length > 0)
			modsList.push(modFolder.trim());
		for (gm in backend.Mods.getGlobalMods())
			if (gm != null && gm.trim().length > 0 && !modsList.contains(gm.trim()))
				modsList.push(gm.trim());

		if (!needsSongModSync(modsList, songs, true))
			return;

		final modsJoined:String = modsList.join('\n');
		final songsJoined:String = (songs != null) ? songs.join('\n') : '';
		untyped __cpp__('psych_uwp_usb::SyncSongAudioBlocking({0}.utf8_str(), {1}.utf8_str())', modsJoined, songsJoined);
		backend.Paths.finalizeModRamCache();
	}

	public static function popPendingRamEntries():String
	{
		return untyped __cpp__('::String(psych_uwp_usb::PopPendingRamEntriesJoined().c_str())');
	}

	public static function isDirectUsbMode():Bool
	{
		return untyped __cpp__('psych_uwp_usb::IsDirectUsbMode()');
	}

	public static function setUSBKeepAliveMode(mode:Int):Void
	{
		untyped __cpp__('psych_uwp_usb::SetUsbKeepAliveMode({0})', mode);
	}

	public static function triggerUSBKeepAlivePulse():Void
	{
		untyped __cpp__('psych_uwp_usb::TriggerUsbKeepAlivePulse()');
	}

	public static function preindexModRootsParallel(roots:Array<String>):Void
	{
		if (roots == null || roots.length == 0)
			return;
		var cleaned:Array<String> = [];
		for (r in roots)
		{
			if (r != null && r.trim().length > 0)
				cleaned.push(r.trim());
		}
		if (cleaned.length == 0)
			return;
		final joined:String = cleaned.join('\n');
		untyped __cpp__('std::string _rootsCopy({0}.utf8_str()); hx::EnterGCFreeZone(); psych_uwp_usb::PreindexModRootsParallel(_rootsCopy.c_str()); hx::ExitGCFreeZone();', joined);
	}

	public static function listDirEntriesFromApp(dirPath:String):String
	{
		if (dirPath == null || dirPath.length == 0)
			return '';
		var out:String = '';
		untyped __cpp__('std::string _dirCopy({0}.utf8_str()); hx::EnterGCFreeZone(); std::string _res = psych_uwp_usb::ListDirTypedFromAppJoined(_dirCopy.c_str()); hx::ExitGCFreeZone(); {1} = ::String(_res.c_str());', dirPath, out);
		return out;
	}

	public static function safeReadDirectoryWin32(dirPath:String):Array<String>
	{
		if (dirPath == null || dirPath.length == 0)
			return [];
		var raw:String = '';
		untyped __cpp__('std::string _dirCopy({0}.utf8_str()); hx::EnterGCFreeZone(); std::string _res = psych_uwp_usb::SafeReadDirWin32Joined(_dirCopy.c_str()); hx::ExitGCFreeZone(); {1} = ::String(_res.c_str());', dirPath, raw);
		if (raw == null || raw.length == 0)
			return [];
		return raw.split('\n');
	}

	public static function peekResolvedXboxRoot():String
	{
		return untyped __cpp__('::String(psych_uwp_usb::GetResolvedRoot().c_str())');
	}

	public static function getUSBLoadState():Int
	{
		return untyped __cpp__('(int)InterlockedCompareExchange(&psych_uwp_usb::g_syncState, 0, 0)');
	}

	public static function isUSBScanStillRunning():Bool
	{
		return untyped __cpp__('InterlockedCompareExchange(&psych_uwp_usb::g_scanActive, 0, 0) != 0');
	}

	public static function getUSBLoadPhase():Int
	{
		return isUSBScanStillRunning() ? 1 : 2;
	}

	public static function didFindUSBMods():Bool
	{
		return untyped __cpp__('InterlockedCompareExchange(&psych_uwp_usb::g_syncFoundMods, 0, 0) != 0');
	}

	public static function getUSBTotalFiles():Int
	{
		return untyped __cpp__('(int)InterlockedCompareExchange(&psych_uwp_usb::g_syncTotalFiles, 0, 0)');
	}

	public static function getUSBDoneFiles():Int
	{
		return untyped __cpp__('(int)InterlockedCompareExchange(&psych_uwp_usb::g_syncDoneFiles, 0, 0)');
	}

	public static function getUSBCurrentMod():String
	{
		return untyped __cpp__('::String(psych_uwp_usb::GetCurrentModLabel().c_str())');
	}

	public static function finalizeUSBModsSession():String
	{
		_cachedXboxRoot = untyped __cpp__('::String(psych_uwp_usb::GetResolvedRoot().c_str())');
		return _cachedXboxRoot;
	}

	public static function clearUSBModsCacheOnExit():Void
	{
		_cachedXboxRoot = 'Z:/xbox_usb_not_connected/xbox/';
		untyped __cpp__('psych_uwp_usb::ClearUsbCacheOnExit()');
	}

	public static function refreshUSBModsRoot(allowBrokerFallback:Bool = false):String
	{
		return getExternalStorageDirectory();
	}

	public static function getExternalStorageDirectory():String
	{
		if (_cachedXboxRoot != null)
			return _cachedXboxRoot;
		_cachedXboxRoot = untyped __cpp__('::String(psych_uwp_usb::GetResolvedRoot().c_str())');
		return _cachedXboxRoot;
	}

	public static function getModsListPath():String
	{
		return getStorageDirectory() + 'modsList.txt';
	}
	#end
	#end
}
