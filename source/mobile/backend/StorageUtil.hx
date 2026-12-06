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
#include <thread>
#include <atomic>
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

static void WaitAction(Windows::Foundation::IAsyncAction^ act, DWORD timeoutMs = 15000)
{
	if (act == nullptr) return;
	HANDLE evt = CreateEventExW(nullptr, nullptr, CREATE_EVENT_MANUAL_RESET, EVENT_ALL_ACCESS);
	if (!evt) return;
	act->Completed = ref new Windows::Foundation::AsyncActionCompletedHandler(
		[evt](Windows::Foundation::IAsyncAction^, Windows::Foundation::AsyncStatus) {
			SetEvent(evt);
		});
	WaitForSingleObjectEx(evt, timeoutMs, FALSE);
	CloseHandle(evt);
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

static std::string WideToUtf8SlashDir(const std::wstring& w)
{
	std::string s = WideToUtf8(w);
	for (auto& ch : s) { if (ch == (char)92) ch = (char)47; }
	if (!s.empty() && s.back() != (char)47) s.push_back((char)47);
	return s;
}

static bool IsDotEntry(const wchar_t* name)
{
	if (!name) return true;
	if (name[0] == (wchar_t)46 && name[1] == 0) return true;
	if (name[0] == (wchar_t)46 && name[1] == (wchar_t)46 && name[2] == 0) return true;
	return false;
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

static void ClearUsbCacheOnExit()
{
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

static void CollectWin32Jobs(
	const std::wstring& srcDir,
	const std::wstring& dstDir,
	const std::string& topModName,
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
		std::string modLabel = topModName.empty() ? WideToUtf8(fd.cFileName) : topModName;

		if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
			if (depth == 0) SetCurrentModLabel(modLabel);
			CollectWin32Jobs(childSrc, childDst, modLabel, depth + 1, outJobs);
		} else {
			outJobs.push_back({ childSrc, childDst, modLabel });
			InterlockedIncrement(&g_syncTotalFiles);
		}
	} while (FindNextFileW(h, &fd));
	FindClose(h);
}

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

struct BrokerCopyJob {
	Windows::Storage::StorageFile^ srcFile;
	Windows::Storage::StorageFolder^ dstFolder;
	std::string modName;
};

static void CollectBrokerJobs(
	Windows::Storage::StorageFolder^ srcFolder,
	Windows::Storage::StorageFolder^ dstFolder,
	const std::string& topModName,
	int depth,
	std::vector<BrokerCopyJob>& outJobs)
{
	if (srcFolder == nullptr || dstFolder == nullptr || depth > 20) return;
	try {
		// Launch GetFilesAsync and GetFoldersAsync concurrently for this directory!
		auto filesOp = srcFolder->GetFilesAsync();
		auto dirsOp = srcFolder->GetFoldersAsync();

		auto files = WaitOp(filesOp, 30000);
		auto subDirs = WaitOp(dirsOp, 30000);

		if (files != nullptr) {
			unsigned int fCount = files->Size;
			for (unsigned int i = 0; i < fCount; ++i) {
				auto f = files->GetAt(i);
				if (f == nullptr) continue;
				std::string label = topModName.empty() ? WideToUtf8(f->Name->Data()) : topModName;
				outJobs.push_back({ f, dstFolder, label });
				InterlockedIncrement(&g_syncTotalFiles);
			}
		}

		if (subDirs != nullptr) {
			unsigned int dCount = subDirs->Size;
			for (unsigned int i = 0; i < dCount; ++i) {
				auto sf = subDirs->GetAt(i);
				if (sf == nullptr || sf->Name == nullptr) continue;
				const wchar_t* wname = sf->Name->Data();
				if (wname && wname[0] == (wchar_t)46) continue;
				std::string modLabel = topModName.empty() ? WideToUtf8(wname) : topModName;
				if (depth == 0) SetCurrentModLabel(modLabel);
				auto dstSub = WaitOp(dstFolder->CreateFolderAsync(sf->Name, Windows::Storage::CreationCollisionOption::OpenIfExists), 15000);
				if (dstSub != nullptr) {
					CollectBrokerJobs(sf, dstSub, modLabel, depth + 1, outJobs);
				}
			}
		}
	} catch (...) {}
}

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
			// Timeout safety: retire all stuck slots so loading never hangs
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

static void StartAsyncUsbSync()
{
	EnsureUsbInit();
	if (InterlockedCompareExchange(&g_syncState, 1, 0) == 1) {
		return; // Already running
	}
	InterlockedExchange(&g_syncState, 1);
	InterlockedExchange(&g_syncPhase, 0);
	InterlockedExchange(&g_syncFoundMods, 0);
	InterlockedExchange(&g_syncTotalFiles, 0);
	InterlockedExchange(&g_syncDoneFiles, 0);
	SetCurrentModLabel("");

	std::thread([]() {
		std::string finalRoot = "Z:/xbox_usb_not_connected/xbox/";

		// Always wipe previous session cache first so unplugged/deleted mods never persist!
		ClearUsbCacheInternal();

		try {
			auto cacheRoot = Windows::Storage::ApplicationData::Current->LocalCacheFolder;
			std::wstring sep(1, (wchar_t)92);

			// 1. Check direct Win32 USB drives (E:, D:, F:..Z:) first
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

				std::vector<Win32CopyJob> jobs;
				jobs.reserve(1024);
				CollectWin32Jobs(foundWin32ModsDir, dstModsDir, "", 0, jobs);

				InterlockedExchange(&g_syncPhase, 2);
				RunWin32ParallelCopy(jobs);
				finalRoot = WideToUtf8SlashDir(dstXboxDir);
			} else {
				// 2. Check WinRT KnownFolders::RemovableDevices broker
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

							// Check if modsFolder actually has any items inside
							auto topFolders = WaitOp(modsFolder->GetFoldersAsync(), 15000);
							auto topFiles = WaitOp(modsFolder->GetFilesAsync(), 15000);
							bool hasAny = (topFolders != nullptr && topFolders->Size > 0) || (topFiles != nullptr && topFiles->Size > 0);
							if (!hasAny) continue;

							InterlockedExchange(&g_syncFoundMods, 1);
							InterlockedExchange(&g_syncPhase, 1);

							// If Win32 path works on this StorageFolder, use 8-thread Win32 fast copy; else 16-slot Broker copy
							if (modsFolder->Path != nullptr && modsFolder->Path->Length() > 0 &&
								HasAnySubdirWin32(modsFolder->Path->Data()) &&
								cacheRoot != nullptr && cacheRoot->Path != nullptr) {
								std::wstring dstUsbRoot = std::wstring(cacheRoot->Path->Data()) + sep + L"usb_mods";
								std::wstring dstXboxDir = dstUsbRoot + sep + L"xbox";
								std::wstring dstModsDir = dstXboxDir + sep + L"mods";
								CreateDirectoryW(dstUsbRoot.c_str(), nullptr);
								CreateDirectoryW(dstXboxDir.c_str(), nullptr);
								CreateDirectoryW(dstModsDir.c_str(), nullptr);

								std::vector<Win32CopyJob> jobs;
								jobs.reserve(1024);
								CollectWin32Jobs(modsFolder->Path->Data(), dstModsDir, "", 0, jobs);

								InterlockedExchange(&g_syncPhase, 2);
								RunWin32ParallelCopy(jobs);
								finalRoot = WideToUtf8SlashDir(dstXboxDir);
							} else if (cacheRoot != nullptr) {
								auto usbRoot = WaitOp(cacheRoot->CreateFolderAsync(L"usb_mods", Windows::Storage::CreationCollisionOption::OpenIfExists));
								auto dstXbox = WaitOp(usbRoot->CreateFolderAsync(L"xbox", Windows::Storage::CreationCollisionOption::OpenIfExists));
								auto dstMods = WaitOp(dstXbox->CreateFolderAsync(L"mods", Windows::Storage::CreationCollisionOption::OpenIfExists));
								if (dstXbox != nullptr && dstMods != nullptr) {
									std::vector<BrokerCopyJob> jobs;
									jobs.reserve(1024);
									CollectBrokerJobs(modsFolder, dstMods, "", 0, jobs);

									InterlockedExchange(&g_syncPhase, 2);
									RunParallelBrokerCopy(jobs);
									if (dstXbox->Path != nullptr && dstXbox->Path->Length() > 0) {
										finalRoot = WideToUtf8SlashDir(dstXbox->Path->Data());
									}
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
