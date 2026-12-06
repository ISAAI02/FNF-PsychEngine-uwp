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
#include <string>
#include <vector>
#include <set>
#include <thread>
#include <atomic>
#include <cwctype>
#include <stdint.h>

namespace psych_uwp_usb {

static INIT_ONCE g_usbOnce = INIT_ONCE_STATIC_INIT;
static CRITICAL_SECTION g_usbLock;

static volatile LONG g_syncState = 0; // 0 = idle, 1 = running, 2 = completed
static volatile LONG g_syncPhase = 0; // 0 = probing, 1 = scanning, 2 = copying
static volatile LONG g_syncFoundMods = 0;
static volatile LONG g_syncTotalFiles = 0;
static volatile LONG g_syncDoneFiles = 0;

static std::string g_currentModName;
static std::string g_resolvedRoot = "Z:/xbox_usb_not_connected/xbox/";

struct BrokerRefs {
	Windows::Storage::StorageFolder^ srcMods;
	Windows::Storage::StorageFolder^ dstMods;
};

static int g_usbMode = 0; // 0 = none, 1 = win32, 2 = broker
static std::wstring g_usbSrcModsWin32;
static std::wstring g_dstModsWin32;
static BrokerRefs* g_brokerRefs = nullptr;
static bool g_hasLooseRootMod = false;
static std::set<std::wstring> g_fullySyncedMods;
static std::set<std::wstring> g_syncedSongs;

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
	DWORD attr = GetFileAttributesW(localPath.c_str());
	return (attr != INVALID_FILE_ATTRIBUTES) && ((attr & FILE_ATTRIBUTE_DIRECTORY) == 0);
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
	if (g_brokerRefs != nullptr) {
		delete g_brokerRefs;
		g_brokerRefs = nullptr;
	}
	g_hasLooseRootMod = false;
	g_fullySyncedMods.clear();
	g_syncedSongs.clear();
}

static void ClearUsbCacheOnExit()
{
	EnterCriticalSection(&g_usbLock);
	ResetUsbSessionTrackingLocked();
	g_resolvedRoot = "Z:/xbox_usb_not_connected/xbox/";
	LeaveCriticalSection(&g_usbLock);

	std::thread([]() {
		ClearUsbCacheInternal();
	}).join();
}

static BOOL CALLBACK InitUsbGlobals(PINIT_ONCE, PVOID, PVOID*)
{
	InitializeCriticalSection(&g_usbLock);
	try {
		Windows::ApplicationModel::Core::CoreApplication::Exiting +=
			ref new Windows::Foundation::EventHandler<Platform::Object^>(
				[](Platform::Object^, Platform::Object^) {
					ClearUsbCacheInternal();
				});
	} catch (...) {}
	return TRUE;
}

static void EnsureUsbInit()
{
	InitOnceExecuteOnce(&g_usbOnce, InitUsbGlobals, nullptr, nullptr);
}

static void SetCurrentModLabel(const std::string& label)
{
	EnterCriticalSection(&g_usbLock);
	g_currentModName = label;
	LeaveCriticalSection(&g_usbLock);
}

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

static bool HasAnySubdirWin32(const std::wstring& dirPath)
{
	std::wstring sep(1, (wchar_t)92);
	std::wstring pattern = dirPath + sep + (wchar_t)42;
	WIN32_FIND_DATAW fd = {};
	HANDLE h = FindFirstFileExW(pattern.c_str(), FindExInfoBasic, &fd, FindExSearchNameMatch, nullptr, 0);
	if (h == INVALID_HANDLE_VALUE) return false;
	bool found = false;
	do {
		if (IsDotEntry(fd.cFileName)) continue;
		if (fd.dwFileAttributes & FILE_ATTRIBUTE_HIDDEN) continue;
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
	DWORD attr = GetFileAttributesW(direct.c_str());
	if (attr != INVALID_FILE_ATTRIBUTES && (attr & FILE_ATTRIBUTE_DIRECTORY)) {
		return direct;
	}

	std::wstring targetLower = ToLowerWide(targetName);
	std::wstring pattern = parentDir + sep + (wchar_t)42;
	WIN32_FIND_DATAW fd = {};
	HANDLE h = FindFirstFileExW(pattern.c_str(), FindExInfoBasic, &fd, FindExSearchNameMatch, nullptr, 0);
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
	DWORD attr = GetFileAttributesW(songsDir.c_str());
	if (attr == INVALID_FILE_ATTRIBUTES || (attr & FILE_ATTRIBUTE_DIRECTORY) == 0) return false;

	std::vector<std::wstring> oneSong = { songTarget };
	std::wstring pattern = songsDir + sep + (wchar_t)42;
	WIN32_FIND_DATAW fd = {};
	HANDLE h = FindFirstFileExW(pattern.c_str(), FindExInfoBasic, &fd, FindExSearchNameMatch, nullptr, 0);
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
// STAGE 1 (WIN32): Fast Lightweight Startup Scan (weeks, data, songs skeleton, icons)
// ============================================================================

static void CollectWin32TreeFiltered(
	const std::wstring& srcDir,
	const std::wstring& dstDir,
	const std::string& modLabel,
	bool skipHeavyMedia,
	bool jsonTxtOnly,
	int depth,
	std::vector<Win32CopyJob>& outJobs)
{
	if (depth > 16) return;
	CreateDirectoryW(dstDir.c_str(), nullptr);

	std::wstring sep(1, (wchar_t)92);
	std::wstring pattern = srcDir + sep + (wchar_t)42;
	WIN32_FIND_DATAW fd = {};
	HANDLE h = FindFirstFileExW(pattern.c_str(), FindExInfoBasic, &fd, FindExSearchNameMatch, nullptr, FIND_FIRST_EX_LARGE_FETCH);
	if (h == INVALID_HANDLE_VALUE) return;

	do {
		if (IsDotEntry(fd.cFileName)) continue;
		if (fd.dwFileAttributes & FILE_ATTRIBUTE_HIDDEN) continue;
		std::wstring childSrc = srcDir + sep + fd.cFileName;
		std::wstring childDst = dstDir + sep + fd.cFileName;

		if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
			if (!jsonTxtOnly) {
				CollectWin32TreeFiltered(childSrc, childDst, modLabel, skipHeavyMedia, false, depth + 1, outJobs);
			}
		} else {
			std::wstring lower = ToLowerWide(fd.cFileName);
			if (jsonTxtOnly && !EndsWithLower(lower, L".json") && !EndsWithLower(lower, L".txt")) continue;
			if (skipHeavyMedia && IsHeavyMediaFile(lower)) continue;
			if (!LocalFileAlreadyCached(childDst)) {
				outJobs.push_back({ childSrc, childDst, modLabel });
				InterlockedIncrement(&g_syncTotalFiles);
			}
		}
	} while (FindNextFileW(h, &fd));
	FindClose(h);
}

static void CreateWin32SongsSkeletonOnly(const std::wstring& srcSongsDir, const std::wstring& dstSongsDir)
{
	CreateDirectoryW(dstSongsDir.c_str(), nullptr);
	std::wstring sep(1, (wchar_t)92);
	std::wstring pattern = srcSongsDir + sep + (wchar_t)42;
	WIN32_FIND_DATAW fd = {};
	HANDLE h = FindFirstFileExW(pattern.c_str(), FindExInfoBasic, &fd, FindExSearchNameMatch, nullptr, FIND_FIRST_EX_LARGE_FETCH);
	if (h == INVALID_HANDLE_VALUE) return;
	do {
		if (IsDotEntry(fd.cFileName)) continue;
		if (fd.dwFileAttributes & FILE_ATTRIBUTE_HIDDEN) continue;
		if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
			std::wstring dstSub = dstSongsDir + sep + fd.cFileName;
			CreateDirectoryW(dstSub.c_str(), nullptr);
		}
	} while (FindNextFileW(h, &fd));
	FindClose(h);
}

static void CollectStage1SubfolderWin32(
	const std::wstring& subLower,
	const std::wstring& subSrc,
	const std::wstring& subDst,
	const std::string& modLabel,
	std::vector<Win32CopyJob>& outJobs)
{
	if (subLower == L"weeks") {
		CollectWin32TreeFiltered(subSrc, subDst, modLabel, true, false, 0, outJobs);
	} else if (subLower == L"data") {
		CollectWin32TreeFiltered(subSrc, subDst, modLabel, true, false, 0, outJobs);
	} else if (subLower == L"songs") {
		CreateWin32SongsSkeletonOnly(subSrc, subDst);
	} else if (subLower == L"stages" || subLower == L"characters") {
		CollectWin32TreeFiltered(subSrc, subDst, modLabel, true, true, 0, outJobs);
	} else if (subLower == L"images") {
		CreateDirectoryW(subDst.c_str(), nullptr);
		std::wstring sep(1, (wchar_t)92);
		const wchar_t* menuDirs[] = { L"icons", L"storymenu", L"menudifficulties", L"menucharacters", L"menubackgrounds" };
		for (size_t i = 0; i < 5; ++i) {
			std::wstring foundMenu = FindChildDirWin32(subSrc, menuDirs[i]);
			if (!foundMenu.empty()) {
				size_t pos = foundMenu.find_last_of((wchar_t)92);
				std::wstring leaf = (pos == std::wstring::npos) ? std::wstring(menuDirs[i]) : foundMenu.substr(pos + 1);
				CollectWin32TreeFiltered(foundMenu, subDst + sep + leaf, modLabel, true, false, 0, outJobs);
			}
		}
	}
}

static void CollectStage1AllModsWin32(
	const std::wstring& srcModsRoot,
	const std::wstring& dstModsRoot,
	bool& outHasLooseRoot,
	std::vector<Win32CopyJob>& outJobs)
{
	outHasLooseRoot = false;
	CreateDirectoryW(dstModsRoot.c_str(), nullptr);

	std::wstring sep(1, (wchar_t)92);
	std::wstring pattern = srcModsRoot + sep + (wchar_t)42;
	WIN32_FIND_DATAW fd = {};
	HANDLE h = FindFirstFileExW(pattern.c_str(), FindExInfoBasic, &fd, FindExSearchNameMatch, nullptr, FIND_FIRST_EX_LARGE_FETCH);
	if (h == INVALID_HANDLE_VALUE) return;

	do {
		if (IsDotEntry(fd.cFileName)) continue;
		if (fd.dwFileAttributes & FILE_ATTRIBUTE_HIDDEN) continue;
		std::wstring childSrc = srcModsRoot + sep + fd.cFileName;
		std::wstring childDst = dstModsRoot + sep + fd.cFileName;
		std::wstring lower = ToLowerWide(fd.cFileName);

		if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
			if (IsStage1RootFile(lower) && !LocalFileAlreadyCached(childDst)) {
				outJobs.push_back({ childSrc, childDst, "mods" });
				InterlockedIncrement(&g_syncTotalFiles);
			}
			continue;
		}

		if (IsReservedModSubfolder(lower)) {
			outHasLooseRoot = true;
			CollectStage1SubfolderWin32(lower, childSrc, childDst, "mods", outJobs);
		} else {
			std::string modLabel = WideToUtf8(fd.cFileName);
			SetCurrentModLabel(modLabel);
			CreateDirectoryW(childDst.c_str(), nullptr);

			std::wstring modPat = childSrc + sep + (wchar_t)42;
			WIN32_FIND_DATAW mfd = {};
			HANDLE mh = FindFirstFileExW(modPat.c_str(), FindExInfoBasic, &mfd, FindExSearchNameMatch, nullptr, FIND_FIRST_EX_LARGE_FETCH);
			if (mh != INVALID_HANDLE_VALUE) {
				do {
					if (IsDotEntry(mfd.cFileName)) continue;
					if (mfd.dwFileAttributes & FILE_ATTRIBUTE_HIDDEN) continue;
					std::wstring mSrc = childSrc + sep + mfd.cFileName;
					std::wstring mDst = childDst + sep + mfd.cFileName;
					std::wstring mLower = ToLowerWide(mfd.cFileName);

					if (mfd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
						CollectStage1SubfolderWin32(mLower, mSrc, mDst, modLabel, outJobs);
					} else if (IsStage1RootFile(mLower) && !LocalFileAlreadyCached(mDst)) {
						outJobs.push_back({ mSrc, mDst, modLabel });
						InterlockedIncrement(&g_syncTotalFiles);
					}
				} while (FindNextFileW(mh, &mfd));
				FindClose(mh);
			}
		}
	} while (FindNextFileW(h, &fd));
	FindClose(h);
}

// ============================================================================
// STAGE 1 (BROKER): Fast Lightweight Startup Scan via WinRT StorageFolder
// ============================================================================

static bool BrokerDstFileExists(Windows::Storage::StorageFolder^ dstFolder, Platform::String^ fileName)
{
	if (dstFolder == nullptr || dstFolder->Path == nullptr || fileName == nullptr) return false;
	std::wstring sep(1, (wchar_t)92);
	std::wstring full = std::wstring(dstFolder->Path->Data()) + sep + fileName->Data();
	return LocalFileAlreadyCached(full);
}

static void CollectBrokerTreeFiltered(
	Windows::Storage::StorageFolder^ srcFolder,
	Windows::Storage::StorageFolder^ dstFolder,
	const std::string& modLabel,
	bool skipHeavyMedia,
	bool jsonTxtOnly,
	int depth,
	std::vector<BrokerCopyJob>& outJobs)
{
	if (srcFolder == nullptr || dstFolder == nullptr || depth > 16) return;
	try {
		auto filesOp = srcFolder->GetFilesAsync();
		auto dirsOp = jsonTxtOnly ? nullptr : srcFolder->GetFoldersAsync();

		auto files = WaitOp(filesOp, 30000);
		auto subDirs = jsonTxtOnly ? nullptr : WaitOp(dirsOp, 30000);

		if (files != nullptr) {
			unsigned int fCount = files->Size;
			for (unsigned int i = 0; i < fCount; ++i) {
				auto f = files->GetAt(i);
				if (f == nullptr || f->Name == nullptr) continue;
				std::wstring lower = ToLowerWide(f->Name->Data());
				if (jsonTxtOnly && !EndsWithLower(lower, L".json") && !EndsWithLower(lower, L".txt")) continue;
				if (skipHeavyMedia && IsHeavyMediaFile(lower)) continue;
				if (!BrokerDstFileExists(dstFolder, f->Name)) {
					outJobs.push_back({ f, dstFolder, modLabel });
					InterlockedIncrement(&g_syncTotalFiles);
				}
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
					CollectBrokerTreeFiltered(sf, dstSub, modLabel, skipHeavyMedia, false, depth + 1, outJobs);
				}
			}
		}
	} catch (...) {}
}

static void CreateBrokerSongsSkeletonOnly(
	Windows::Storage::StorageFolder^ srcSongs,
	Windows::Storage::StorageFolder^ dstSongs)
{
	if (srcSongs == nullptr || dstSongs == nullptr) return;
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
			} else {
				WaitOp(dstSongs->CreateFolderAsync(sf->Name, Windows::Storage::CreationCollisionOption::OpenIfExists), 10000);
			}
		}
	} catch (...) {}
}

static void CollectStage1SubfolderBroker(
	const std::wstring& subLower,
	Windows::Storage::StorageFolder^ subSrc,
	Windows::Storage::StorageFolder^ parentDst,
	const std::string& modLabel,
	std::vector<BrokerCopyJob>& outJobs)
{
	if (subSrc == nullptr || parentDst == nullptr) return;
	if (subLower != L"weeks" && subLower != L"data" && subLower != L"songs" &&
		subLower != L"stages" && subLower != L"characters" && subLower != L"images") {
		return;
	}

	auto subDst = WaitOp(parentDst->CreateFolderAsync(subSrc->Name, Windows::Storage::CreationCollisionOption::OpenIfExists), 15000);
	if (subDst == nullptr) return;

	if (subLower == L"weeks" || subLower == L"data") {
		CollectBrokerTreeFiltered(subSrc, subDst, modLabel, true, false, 0, outJobs);
	} else if (subLower == L"songs") {
		CreateBrokerSongsSkeletonOnly(subSrc, subDst);
	} else if (subLower == L"stages" || subLower == L"characters") {
		CollectBrokerTreeFiltered(subSrc, subDst, modLabel, true, true, 0, outJobs);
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
						CollectBrokerTreeFiltered(idir, iDst, modLabel, true, false, 0, outJobs);
					}
				}
			}
		}
	}
}

static void CollectStage1AllModsBroker(
	Windows::Storage::StorageFolder^ srcModsRoot,
	Windows::Storage::StorageFolder^ dstModsRoot,
	bool& outHasLooseRoot,
	std::vector<BrokerCopyJob>& outJobs)
{
	outHasLooseRoot = false;
	if (srcModsRoot == nullptr || dstModsRoot == nullptr) return;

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
				if (IsStage1RootFile(ToLowerWide(f->Name->Data())) && !BrokerDstFileExists(dstModsRoot, f->Name)) {
					outJobs.push_back({ f, dstModsRoot, "mods" });
					InterlockedIncrement(&g_syncTotalFiles);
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
					CollectStage1SubfolderBroker(lower, d, dstModsRoot, "mods", outJobs);
				} else {
					std::string modLabel = WideToUtf8(wname);
					SetCurrentModLabel(modLabel);
					auto modDst = WaitOp(dstModsRoot->CreateFolderAsync(d->Name, Windows::Storage::CreationCollisionOption::OpenIfExists), 15000);
					if (modDst == nullptr) continue;

					auto mFilesOp = d->GetFilesAsync();
					auto mDirsOp = d->GetFoldersAsync();
					auto mFiles = WaitOp(mFilesOp, 20000);
					auto mDirs = WaitOp(mDirsOp, 20000);

					if (mFiles != nullptr) {
						unsigned int mfc = mFiles->Size;
						for (unsigned int k = 0; k < mfc; ++k) {
							auto mf = mFiles->GetAt(k);
							if (mf == nullptr || mf->Name == nullptr) continue;
							if (IsStage1RootFile(ToLowerWide(mf->Name->Data())) && !BrokerDstFileExists(modDst, mf->Name)) {
								outJobs.push_back({ mf, modDst, modLabel });
								InterlockedIncrement(&g_syncTotalFiles);
							}
						}
					}

					if (mDirs != nullptr) {
						unsigned int mdc = mDirs->Size;
						for (unsigned int k = 0; k < mdc; ++k) {
							auto md = mDirs->GetAt(k);
							if (md == nullptr || md->Name == nullptr) continue;
							CollectStage1SubfolderBroker(ToLowerWide(md->Name->Data()), md, modDst, modLabel, outJobs);
						}
					}
				}
			}
		}
	} catch (...) {}
}

// ============================================================================
// STAGE 2: On-Demand Per-Mod + Per-Song Sync (Called inside Psych LoadingState)
// ============================================================================

static void CollectWin32ModExcludeSongs(
	const std::wstring& srcDir,
	const std::wstring& dstDir,
	const std::string& modLabel,
	bool rootLooseOnly,
	int depth,
	std::vector<Win32CopyJob>& outJobs)
{
	if (depth > 20) return;
	CreateDirectoryW(dstDir.c_str(), nullptr);

	std::wstring sep(1, (wchar_t)92);
	std::wstring pattern = srcDir + sep + (wchar_t)42;
	WIN32_FIND_DATAW fd = {};
	HANDLE h = FindFirstFileExW(pattern.c_str(), FindExInfoBasic, &fd, FindExSearchNameMatch, nullptr, FIND_FIRST_EX_LARGE_FETCH);
	if (h == INVALID_HANDLE_VALUE) return;

	do {
		if (IsDotEntry(fd.cFileName)) continue;
		if (fd.dwFileAttributes & FILE_ATTRIBUTE_HIDDEN) continue;
		std::wstring childSrc = srcDir + sep + fd.cFileName;
		std::wstring childDst = dstDir + sep + fd.cFileName;

		if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
			if (depth == 0) {
				std::wstring subLower = ToLowerWide(fd.cFileName);
				if (subLower == L"songs") continue;
				if (rootLooseOnly && !IsReservedModSubfolder(subLower)) continue;
			}
			CollectWin32ModExcludeSongs(childSrc, childDst, modLabel, false, depth + 1, outJobs);
		} else {
			if (!LocalFileAlreadyCached(childDst)) {
				outJobs.push_back({ childSrc, childDst, modLabel });
				InterlockedIncrement(&g_syncTotalFiles);
			}
		}
	} while (FindNextFileW(h, &fd));
	FindClose(h);
}

static void CollectWin32SongAudioOnly(
	const std::wstring& modSrcDir,
	const std::wstring& modDstDir,
	const std::string& modLabel,
	const std::vector<std::wstring>& targetSongs,
	std::vector<Win32CopyJob>& outJobs)
{
	if (targetSongs.empty()) return;
	std::wstring srcSongs = FindChildDirWin32(modSrcDir, L"songs");
	if (srcSongs.empty()) return;

	std::wstring sep(1, (wchar_t)92);
	std::wstring dstSongs = modDstDir + sep + L"songs";
	CreateDirectoryW(dstSongs.c_str(), nullptr);

	std::wstring pattern = srcSongs + sep + (wchar_t)42;
	WIN32_FIND_DATAW fd = {};
	HANDLE h = FindFirstFileExW(pattern.c_str(), FindExInfoBasic, &fd, FindExSearchNameMatch, nullptr, FIND_FIRST_EX_LARGE_FETCH);
	if (h == INVALID_HANDLE_VALUE) return;

	do {
		if (IsDotEntry(fd.cFileName)) continue;
		if (fd.dwFileAttributes & FILE_ATTRIBUTE_HIDDEN) continue;
		if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) continue;
		if (MatchesAnySongTarget(fd.cFileName, targetSongs)) {
			CollectWin32TreeFiltered(
				srcSongs + sep + fd.cFileName,
				dstSongs + sep + fd.cFileName,
				modLabel,
				false,
				false,
				0,
				outJobs);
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

static void CollectBrokerModExcludeSongs(
	Windows::Storage::StorageFolder^ srcDir,
	Windows::Storage::StorageFolder^ dstDir,
	const std::string& modLabel,
	bool rootLooseOnly,
	int depth,
	std::vector<BrokerCopyJob>& outJobs)
{
	if (srcDir == nullptr || dstDir == nullptr || depth > 20) return;
	try {
		auto filesOp = srcDir->GetFilesAsync();
		auto dirsOp = srcDir->GetFoldersAsync();
		auto files = WaitOp(filesOp, 30000);
		auto subDirs = WaitOp(dirsOp, 30000);

		if (files != nullptr) {
			unsigned int fc = files->Size;
			for (unsigned int i = 0; i < fc; ++i) {
				auto f = files->GetAt(i);
				if (f == nullptr || f->Name == nullptr) continue;
				if (!BrokerDstFileExists(dstDir, f->Name)) {
					outJobs.push_back({ f, dstDir, modLabel });
					InterlockedIncrement(&g_syncTotalFiles);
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
				if (depth == 0) {
					std::wstring subLower = ToLowerWide(wname);
					if (subLower == L"songs") continue;
					if (rootLooseOnly && !IsReservedModSubfolder(subLower)) continue;
				}
				auto dstSub = WaitOp(dstDir->CreateFolderAsync(sf->Name, Windows::Storage::CreationCollisionOption::OpenIfExists), 15000);
				if (dstSub != nullptr) {
					CollectBrokerModExcludeSongs(sf, dstSub, modLabel, false, depth + 1, outJobs);
				}
			}
		}
	} catch (...) {}
}

static void CollectBrokerSongAudioOnly(
	Windows::Storage::StorageFolder^ modSrc,
	Windows::Storage::StorageFolder^ modDst,
	const std::string& modLabel,
	const std::vector<std::wstring>& targetSongs,
	std::vector<BrokerCopyJob>& outJobs)
{
	if (modSrc == nullptr || modDst == nullptr || targetSongs.empty()) return;
	auto srcSongs = FindChildFolderBroker(modSrc, L"songs");
	if (srcSongs == nullptr) return;
	auto dstSongs = WaitOp(modDst->CreateFolderAsync(srcSongs->Name, Windows::Storage::CreationCollisionOption::OpenIfExists), 15000);
	if (dstSongs == nullptr) return;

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
					CollectBrokerTreeFiltered(sd, dstSongSub, modLabel, false, false, 0, outJobs);
				}
			}
		}
	} catch (...) {}
}

// ============================================================================
// PARALLEL COPY EXECUTORS
// ============================================================================

static void RunParallelBrokerCopy(const std::vector<BrokerCopyJob>& jobs)
{
	if (jobs.empty()) return;
	const size_t kSlots = 16;
	const size_t total = jobs.size();
	size_t nextIdx = 0;

	HANDLE events[kSlots] = {};
	bool slotBusy[kSlots] = {};
	size_t activeCount = 0;

	for (size_t s = 0; s < kSlots; ++s) {
		events[s] = CreateEventExW(nullptr, nullptr, CREATE_EVENT_MANUAL_RESET, EVENT_ALL_ACCESS);
	}

	auto launchSlot = [&](size_t s) {
		while (nextIdx < total) {
			const auto& job = jobs[nextIdx++];
			ResetEvent(events[s]);
			try {
				SetCurrentModLabel(job.modName);
				auto op = job.srcFile->CopyAsync(
					job.dstFolder,
					job.srcFile->Name,
					Windows::Storage::NameCollisionOption::ReplaceExisting
				);
				HANDLE hEvt = events[s];
				op->Completed = ref new Windows::Foundation::AsyncOperationCompletedHandler<Windows::Storage::StorageFile^>(
					[hEvt](Windows::Foundation::IAsyncOperation<Windows::Storage::StorageFile^>^, Windows::Foundation::AsyncStatus) {
						SetEvent(hEvt);
					});
				slotBusy[s] = true;
				activeCount++;
				return;
			} catch (...) {
				InterlockedIncrement(&g_syncDoneFiles);
			}
		}
	};

	for (size_t s = 0; s < kSlots && nextIdx < total; ++s) {
		launchSlot(s);
	}

	while (activeCount > 0) {
		HANDLE waitHandles[kSlots];
		size_t waitSlotMap[kSlots];
		DWORD waitCount = 0;
		for (size_t s = 0; s < kSlots; ++s) {
			if (slotBusy[s]) {
				waitHandles[waitCount] = events[s];
				waitSlotMap[waitCount] = s;
				waitCount++;
			}
		}
		if (waitCount == 0) break;

		DWORD wr = WaitForMultipleObjectsEx(waitCount, waitHandles, FALSE, 60000, FALSE);
		if (wr >= WAIT_OBJECT_0 && wr < WAIT_OBJECT_0 + waitCount) {
			for (DWORD w = 0; w < waitCount; ++w) {
				if (WaitForSingleObjectEx(waitHandles[w], 0, FALSE) == WAIT_OBJECT_0) {
					size_t s = waitSlotMap[w];
					slotBusy[s] = false;
					activeCount--;
					InterlockedIncrement(&g_syncDoneFiles);
					launchSlot(s);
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
		if (events[s]) CloseHandle(events[s]);
	}
}

static void RunWin32ParallelCopy(const std::vector<Win32CopyJob>& jobs)
{
	if (jobs.empty()) return;
	std::atomic<size_t> nextIdx{0};
	const size_t total = jobs.size();
	const unsigned int numThreads = (total < 8) ? (unsigned int)total : 8u;

	std::vector<std::thread> pool;
	pool.reserve(numThreads);
	for (unsigned int t = 0; t < numThreads; ++t) {
		pool.emplace_back([&]() {
			for (;;) {
				size_t idx = nextIdx.fetch_add(1);
				if (idx >= total) break;
				const auto& job = jobs[idx];
				if ((idx & 7u) == 0) SetCurrentModLabel(job.modName);
				CopyFileExW(job.srcFile.c_str(), job.dstFile.c_str(), nullptr, nullptr, nullptr, 0);
				SetFileAttributesW(job.dstFile.c_str(), FILE_ATTRIBUTE_NORMAL);
				InterlockedIncrement(&g_syncDoneFiles);
			}
		});
	}
	for (auto& th : pool) th.join();
}

// ============================================================================
// ENTRYPOINT 1: Fast Startup Metadata Sync (Only weeks, data, songs skeleton, icons)
// ============================================================================

static void StartAsyncUsbSync()
{
	EnsureUsbInit();
	if (InterlockedCompareExchange(&g_syncState, 1, 0) == 1) {
		return;
	}
	InterlockedExchange(&g_syncState, 1);
	InterlockedExchange(&g_syncPhase, 0);
	InterlockedExchange(&g_syncFoundMods, 0);
	InterlockedExchange(&g_syncTotalFiles, 0);
	InterlockedExchange(&g_syncDoneFiles, 0);
	SetCurrentModLabel("");

	std::thread([]() {
		std::string finalRoot = "Z:/xbox_usb_not_connected/xbox/";

		EnterCriticalSection(&g_usbLock);
		ResetUsbSessionTrackingLocked();
		LeaveCriticalSection(&g_usbLock);

		ClearUsbCacheInternal();

		try {
			auto cacheRoot = Windows::Storage::ApplicationData::Current->LocalCacheFolder;
			std::wstring sep(1, (wchar_t)92);

			std::wstring foundWin32ModsDir;
			const wchar_t driveOrder[] = L"EDFGHIJKLMNOPQRSTUVWXYZ";
			for (size_t di = 0; driveOrder[di] != 0; ++di) {
				std::wstring candidate = std::wstring(1, driveOrder[di]) + L":" + sep + L"xbox" + sep + L"mods";
				if (HasAnySubdirWin32(candidate)) {
					foundWin32ModsDir = candidate;
					break;
				}
			}

			if (!foundWin32ModsDir.empty() && cacheRoot != nullptr && cacheRoot->Path != nullptr) {
				InterlockedExchange(&g_syncFoundMods, 1);
				InterlockedExchange(&g_syncPhase, 1);

				std::wstring dstUsbRoot = std::wstring(cacheRoot->Path->Data()) + sep + L"usb_mods";
				std::wstring dstXboxDir = dstUsbRoot + sep + L"xbox";
				std::wstring dstModsDir = dstXboxDir + sep + L"mods";
				CreateDirectoryW(dstUsbRoot.c_str(), nullptr);
				CreateDirectoryW(dstXboxDir.c_str(), nullptr);
				CreateDirectoryW(dstModsDir.c_str(), nullptr);

				bool hasLooseRoot = false;
				std::vector<Win32CopyJob> jobs;
				jobs.reserve(256);
				CollectStage1AllModsWin32(foundWin32ModsDir, dstModsDir, hasLooseRoot, jobs);

				InterlockedExchange(&g_syncPhase, 2);
				RunWin32ParallelCopy(jobs);
				finalRoot = WideToUtf8SlashDir(dstXboxDir);

				EnterCriticalSection(&g_usbLock);
				g_usbMode = 1;
				g_usbSrcModsWin32 = foundWin32ModsDir;
				g_dstModsWin32 = dstModsDir;
				g_hasLooseRootMod = hasLooseRoot;
				if (!hasLooseRoot) g_fullySyncedMods.insert(L"__root__");
				LeaveCriticalSection(&g_usbLock);
			} else {
				auto rem = Windows::Storage::KnownFolders::RemovableDevices;
				if (rem != nullptr) {
					auto drives = WaitOp(rem->GetFoldersAsync(), 10000);
					if (drives != nullptr) {
						for (unsigned int i = 0; i < drives->Size; ++i) {
							auto drv = drives->GetAt(i);
							if (drv == nullptr) continue;

							auto xboxItem = WaitOp(drv->TryGetItemAsync(L"xbox"), 10000);
							if (xboxItem == nullptr || !xboxItem->IsOfType(Windows::Storage::StorageItemTypes::Folder))
								continue;

							auto xboxFolder = safe_cast<Windows::Storage::StorageFolder^>(xboxItem);
							auto modsItem = WaitOp(xboxFolder->TryGetItemAsync(L"mods"), 10000);
							if (modsItem == nullptr || !modsItem->IsOfType(Windows::Storage::StorageItemTypes::Folder))
								continue;

							auto modsFolder = safe_cast<Windows::Storage::StorageFolder^>(modsItem);

							auto topFoldersOp = modsFolder->GetFoldersAsync();
							auto topFilesOp = modsFolder->GetFilesAsync();
							auto topFolders = WaitOp(topFoldersOp, 15000);
							auto topFiles = WaitOp(topFilesOp, 15000);
							bool hasAny = (topFolders != nullptr && topFolders->Size > 0) || (topFiles != nullptr && topFiles->Size > 0);
							if (!hasAny) continue;

							InterlockedExchange(&g_syncFoundMods, 1);
							InterlockedExchange(&g_syncPhase, 1);

							if (modsFolder->Path != nullptr && modsFolder->Path->Length() > 0 &&
								HasAnySubdirWin32(modsFolder->Path->Data()) &&
								cacheRoot != nullptr && cacheRoot->Path != nullptr) {
								std::wstring srcWin32 = modsFolder->Path->Data();
								std::wstring dstUsbRoot = std::wstring(cacheRoot->Path->Data()) + sep + L"usb_mods";
								std::wstring dstXboxDir = dstUsbRoot + sep + L"xbox";
								std::wstring dstModsDir = dstXboxDir + sep + L"mods";
								CreateDirectoryW(dstUsbRoot.c_str(), nullptr);
								CreateDirectoryW(dstXboxDir.c_str(), nullptr);
								CreateDirectoryW(dstModsDir.c_str(), nullptr);

								bool hasLooseRoot = false;
								std::vector<Win32CopyJob> jobs;
								jobs.reserve(256);
								CollectStage1AllModsWin32(srcWin32, dstModsDir, hasLooseRoot, jobs);

								InterlockedExchange(&g_syncPhase, 2);
								RunWin32ParallelCopy(jobs);
								finalRoot = WideToUtf8SlashDir(dstXboxDir);

								EnterCriticalSection(&g_usbLock);
								g_usbMode = 1;
								g_usbSrcModsWin32 = srcWin32;
								g_dstModsWin32 = dstModsDir;
								g_hasLooseRootMod = hasLooseRoot;
								if (!hasLooseRoot) g_fullySyncedMods.insert(L"__root__");
								LeaveCriticalSection(&g_usbLock);
							} else if (cacheRoot != nullptr) {
								auto usbRoot = WaitOp(cacheRoot->CreateFolderAsync(L"usb_mods", Windows::Storage::CreationCollisionOption::OpenIfExists));
								auto dstXbox = WaitOp(usbRoot->CreateFolderAsync(L"xbox", Windows::Storage::CreationCollisionOption::OpenIfExists));
								auto dstMods = WaitOp(dstXbox->CreateFolderAsync(L"mods", Windows::Storage::CreationCollisionOption::OpenIfExists));
								if (dstXbox != nullptr && dstMods != nullptr) {
									bool hasLooseRoot = false;
									std::vector<BrokerCopyJob> jobs;
									jobs.reserve(256);
									CollectStage1AllModsBroker(modsFolder, dstMods, hasLooseRoot, jobs);

									InterlockedExchange(&g_syncPhase, 2);
									RunParallelBrokerCopy(jobs);
									if (dstXbox->Path != nullptr && dstXbox->Path->Length() > 0) {
										finalRoot = WideToUtf8SlashDir(dstXbox->Path->Data());
									}

									EnterCriticalSection(&g_usbLock);
									g_usbMode = 2;
									if (dstMods->Path != nullptr) g_dstModsWin32 = dstMods->Path->Data();
									if (g_brokerRefs != nullptr) delete g_brokerRefs;
									g_brokerRefs = new BrokerRefs{ modsFolder, dstMods };
									g_hasLooseRootMod = hasLooseRoot;
									if (!hasLooseRoot) g_fullySyncedMods.insert(L"__root__");
									LeaveCriticalSection(&g_usbLock);
								}
							}
							break;
						}
					}
				}
			}
		} catch (...) {}

		EnterCriticalSection(&g_usbLock);
		g_resolvedRoot = finalRoot;
		LeaveCriticalSection(&g_usbLock);

		InterlockedExchange(&g_syncState, 2);
	}).detach();
}

// ============================================================================
// ENTRYPOINT 2: On-Demand Song & Mod Asset Sync (Psych LoadingState + Freeplay Preview)
// ============================================================================

static bool NeedsSongModSync(const char* modsJoinedUtf8, const char* songsJoinedUtf8, bool onlyAudio)
{
	EnsureUsbInit();
	std::vector<std::wstring> reqMods = SplitLinesWide(modsJoinedUtf8);
	std::vector<std::wstring> reqSongs = SplitLinesWide(songsJoinedUtf8);

	EnterCriticalSection(&g_usbLock);
	if (g_usbMode == 0) {
		LeaveCriticalSection(&g_usbLock);
		return false;
	}
	if (g_hasLooseRootMod) {
		reqMods.insert(reqMods.begin(), L"__root__");
	}
	std::wstring dstModsRoot = g_dstModsWin32;

	bool needed = false;
	std::wstring sep(1, (wchar_t)92);
	for (const auto& m : reqMods) {
		std::wstring ml = ToLowerWide(m);
		if (!onlyAudio && g_fullySyncedMods.find(ml) == g_fullySyncedMods.end()) {
			needed = true;
			break;
		}

		std::wstring modDst = (ml == L"__root__") ? dstModsRoot : FindChildDirWin32(dstModsRoot, m);
		if (modDst.empty()) continue;

		for (const auto& s : reqSongs) {
			std::wstring sk = NormalizeSongKey(s);
			if (sk.empty()) continue;
			std::wstring songKey = ml + L"|" + sk;
			if (g_syncedSongs.find(songKey) == g_syncedSongs.end()) {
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
	bool onlyAudio)
{
	int mode = 0;
	std::wstring srcWin32;
	std::wstring dstWin32;
	Windows::Storage::StorageFolder^ brokerSrc = nullptr;
	Windows::Storage::StorageFolder^ brokerDst = nullptr;
	std::vector<std::wstring> targetMods = rawMods;
	std::vector<bool> modNeedsFull;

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
	for (const auto& m : targetMods) {
		bool nf = (!onlyAudio) && (g_fullySyncedMods.find(ToLowerWide(m)) == g_fullySyncedMods.end());
		modNeedsFull.push_back(nf);
	}
	LeaveCriticalSection(&g_usbLock);

	if (mode == 1 && !srcWin32.empty() && !dstWin32.empty()) {
		InterlockedExchange(&g_syncPhase, 1);
		std::vector<Win32CopyJob> jobs;
		jobs.reserve(512);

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
			CreateDirectoryW(modDst.c_str(), nullptr);

			if (modNeedsFull[i]) {
				CollectWin32ModExcludeSongs(modSrc, modDst, modLabel, isRoot, 0, jobs);
			}
			if (!reqSongs.empty()) {
				CollectWin32SongAudioOnly(modSrc, modDst, modLabel, reqSongs, jobs);
			}
		}

		InterlockedExchange(&g_syncPhase, 2);
		RunWin32ParallelCopy(jobs);
	} else if (mode == 2 && brokerSrc != nullptr && brokerDst != nullptr) {
		InterlockedExchange(&g_syncPhase, 1);
		std::vector<BrokerCopyJob> jobs;
		jobs.reserve(512);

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

			if (modNeedsFull[i]) {
				CollectBrokerModExcludeSongs(mSrc, mDst, modLabel, isRoot, 0, jobs);
			}
			if (!reqSongs.empty()) {
				CollectBrokerSongAudioOnly(mSrc, mDst, modLabel, reqSongs, jobs);
			}
		}

		InterlockedExchange(&g_syncPhase, 2);
		RunParallelBrokerCopy(jobs);
	}

	EnterCriticalSection(&g_usbLock);
	for (const auto& m : targetMods) {
		std::wstring ml = ToLowerWide(m);
		if (!onlyAudio) {
			g_fullySyncedMods.insert(ml);
		}
		for (const auto& s : reqSongs) {
			std::wstring sk = NormalizeSongKey(s);
			if (!sk.empty()) {
				g_syncedSongs.insert(ml + L"|" + sk);
			}
		}
	}
	LeaveCriticalSection(&g_usbLock);
}

static void StartAsyncSongModSync(const char* modsJoinedUtf8, const char* songsJoinedUtf8)
{
	EnsureUsbInit();
	while (InterlockedCompareExchange(&g_syncState, 0, 0) == 1) {
		Sleep(5);
	}
	InterlockedExchange(&g_syncState, 1);
	InterlockedExchange(&g_syncPhase, 1);
	InterlockedExchange(&g_syncTotalFiles, 0);
	InterlockedExchange(&g_syncDoneFiles, 0);
	SetCurrentModLabel("");

	std::vector<std::wstring> modsVec = SplitLinesWide(modsJoinedUtf8);
	std::vector<std::wstring> songsVec = SplitLinesWide(songsJoinedUtf8);

	std::thread([modsVec, songsVec]() {
		try {
			ExecuteScopedModAndSongSync(modsVec, songsVec, false);
		} catch (...) {}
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
	InterlockedExchange(&g_syncPhase, 1);
	InterlockedExchange(&g_syncTotalFiles, 0);
	InterlockedExchange(&g_syncDoneFiles, 0);

	std::vector<std::wstring> modsVec = SplitLinesWide(modsJoinedUtf8);
	std::vector<std::wstring> songsVec = SplitLinesWide(songsJoinedUtf8);
	try {
		ExecuteScopedModAndSongSync(modsVec, songsVec, true);
	} catch (...) {}
	InterlockedExchange(&g_syncState, 2);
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

} // namespace psych_uwp_usb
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
		return #if android haxe.io.Path.addTrailingSlash(AndroidContext.getExternalFilesDir()) #elseif ios lime.system.System.documentsDirectory #elseif winrt haxe.io.Path.addTrailingSlash(lime.system.System.applicationStorageDirectory) #else Sys.getCwd() #end;

	public static function saveContent(fileName:String, fileData:String, ?alert:Bool = true):Void
	{
		final folder:String = #if android StorageUtil.getExternalStorageDirectory() + #else StorageUtil.getStorageDirectory() + #end 'saves/';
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

	public static function startInitialUSBModsLoad():Void
	{
		_cachedXboxRoot = null;
		untyped __cpp__('psych_uwp_usb::StartAsyncUsbSync()');
	}

	public static function needsSongModSync(mods:Array<String>, songs:Array<String>, onlyAudio:Bool = false):Bool
	{
		final modsJoined:String = (mods != null) ? mods.join('\n') : '';
		final songsJoined:String = (songs != null) ? songs.join('\n') : '';
		return untyped __cpp__('psych_uwp_usb::NeedsSongModSync({0}.utf8_str(), {1}.utf8_str(), {2})', modsJoined, songsJoined, onlyAudio);
	}

	public static function startSongModSync(mods:Array<String>, songs:Array<String>):Void
	{
		final modsJoined:String = (mods != null) ? mods.join('\n') : '';
		final songsJoined:String = (songs != null) ? songs.join('\n') : '';
		untyped __cpp__('psych_uwp_usb::StartAsyncSongModSync({0}.utf8_str(), {1}.utf8_str())', modsJoined, songsJoined);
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
		backend.Paths.rebuildModRamCache();
	}

	public static function getUSBLoadState():Int
	{
		return untyped __cpp__('(int)InterlockedCompareExchange(&psych_uwp_usb::g_syncState, 0, 0)');
	}

	public static function getUSBLoadPhase():Int
	{
		return untyped __cpp__('(int)InterlockedCompareExchange(&psych_uwp_usb::g_syncPhase, 0, 0)');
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

	#if android
	// always force path due to haxe
	public static function getExternalStorageDirectory():String
		return '/sdcard/.PsychEngine/';

	public static function requestPermissions():Void
	{
		if (AndroidVersion.SDK_INT >= AndroidVersionCode.TIRAMISU)
			AndroidPermissions.requestPermissions(['READ_MEDIA_IMAGES', 'READ_MEDIA_VIDEO', 'READ_MEDIA_AUDIO', 'READ_MEDIA_VISUAL_USER_SELECTED']);
		else
			AndroidPermissions.requestPermissions(['READ_EXTERNAL_STORAGE', 'WRITE_EXTERNAL_STORAGE']);

		if (!AndroidEnvironment.isExternalStorageManager())
			AndroidSettings.requestSetting('MANAGE_APP_ALL_FILES_ACCESS_PERMISSION');

		if ((AndroidVersion.SDK_INT >= AndroidVersionCode.TIRAMISU
			&& !AndroidPermissions.getGrantedPermissions().contains('android.permission.READ_MEDIA_IMAGES'))
			|| (AndroidVersion.SDK_INT < AndroidVersionCode.TIRAMISU
				&& !AndroidPermissions.getGrantedPermissions().contains('android.permission.READ_EXTERNAL_STORAGE')))
			CoolUtil.showPopUp(Language.getPhrase('permissions_message', 'If you accepted the permissions you are all good!\nIf you didn\'t then expect a crash\nPress OK to see what happens'),
				Language.getPhrase('mobile_notice', "Notice!"));

		try
		{
			if (!FileSystem.exists(StorageUtil.getStorageDirectory()))
				FileSystem.createDirectory(StorageUtil.getStorageDirectory());
		}
		catch (e:Dynamic)
		{
			CoolUtil.showPopUp(Language.getPhrase('create_directory_error', 'Please create directory to\n{1}\nPress OK to close the game', [StorageUtil.getStorageDirectory()]), Language.getPhrase('mobile_error', "Error!"));
			lime.system.System.exit(1);
		}

		try
		{
			if (!FileSystem.exists(StorageUtil.getExternalStorageDirectory() + 'mods'))
				FileSystem.createDirectory(StorageUtil.getExternalStorageDirectory() + 'mods');
		}
		catch (e:Dynamic)
		{
			CoolUtil.showPopUp(Language.getPhrase('create_directory_error', 'Please create directory to\n{1}\nPress OK to close the game', [StorageUtil.getExternalStorageDirectory()]), Language.getPhrase('mobile_error', "Error!"));
			lime.system.System.exit(1);
		}
	}
	#end
	#end
}
