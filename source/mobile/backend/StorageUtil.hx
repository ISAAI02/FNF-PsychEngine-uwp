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
#include <stdint.h>

namespace psych_uwp_usb {

template <typename T>
static T WaitOp(Windows::Foundation::IAsyncOperation<T>^ op, DWORD timeoutMs = 15000)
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

static std::string WideToUtf8Slash(const std::wstring& w)
{
	if (w.empty()) return std::string();
	int n = WideCharToMultiByte(CP_UTF8, 0, w.c_str(), -1, nullptr, 0, nullptr, nullptr);
	if (n <= 1) return std::string();
	std::string s((size_t)(n - 1), (char)0);
	WideCharToMultiByte(CP_UTF8, 0, w.c_str(), -1, &s[0], n, nullptr, nullptr);
	for (auto& ch : s) { if (ch == (char)92) ch = (char)47; }
	if (!s.empty() && s.back() != (char)47) s.push_back((char)47);
	return s;
}

static bool CanWin32EnumDir(const std::wstring& dirPath)
{
	if (dirPath.empty()) return false;
	std::wstring pattern = dirPath;
	if (pattern.back() != (wchar_t)92 && pattern.back() != (wchar_t)47) pattern += (wchar_t)92;
	pattern += (wchar_t)42;
	WIN32_FIND_DATAW fd = {};
	HANDLE h = FindFirstFileExW(pattern.c_str(), FindExInfoBasic, &fd, FindExSearchNameMatch, nullptr, 0);
	if (h == INVALID_HANDLE_VALUE) return false;
	FindClose(h);
	return true;
}

static void MirrorStorageFolder(Windows::Storage::StorageFolder^ src, Windows::Storage::StorageFolder^ dst, int depth)
{
	if (src == nullptr || dst == nullptr || depth > 12) return;
	try {
		auto files = WaitOp(src->GetFilesAsync());
		if (files != nullptr) {
			for (unsigned int i = 0; i < files->Size; ++i) {
				auto f = files->GetAt(i);
				if (f == nullptr) continue;
				bool needCopy = true;
				auto existing = WaitOp(dst->TryGetItemAsync(f->Name));
				if (existing != nullptr && existing->IsOfType(Windows::Storage::StorageItemTypes::File)) {
					auto pSrc = WaitOp(f->GetBasicPropertiesAsync());
					auto pDst = WaitOp(existing->GetBasicPropertiesAsync());
					if (pSrc != nullptr && pDst != nullptr && pSrc->Size == pDst->Size) {
						needCopy = false;
					}
				}
				if (needCopy) {
					WaitOp(f->CopyAsync(dst, f->Name, Windows::Storage::NameCollisionOption::ReplaceExisting), 60000);
				}
			}
		}
		auto subFolders = WaitOp(src->GetFoldersAsync());
		if (subFolders != nullptr) {
			for (unsigned int i = 0; i < subFolders->Size; ++i) {
				auto sf = subFolders->GetAt(i);
				if (sf == nullptr) continue;
				auto dstSub = WaitOp(dst->CreateFolderAsync(sf->Name, Windows::Storage::CreationCollisionOption::OpenIfExists));
				if (dstSub != nullptr) {
					MirrorStorageFolder(sf, dstSub, depth + 1);
				}
			}
		}
	} catch (...) {}
}

static std::string ProbeAndSyncRemovableXboxMods()
{
	std::string resolvedRoot;
	std::thread worker([&resolvedRoot]() {
		try {
			auto rem = Windows::Storage::KnownFolders::RemovableDevices;
			if (rem == nullptr) return;
			auto drives = WaitOp(rem->GetFoldersAsync());
			if (drives == nullptr) return;

			for (unsigned int i = 0; i < drives->Size; ++i) {
				auto drv = drives->GetAt(i);
				if (drv == nullptr) continue;

				auto xboxItem = WaitOp(drv->TryGetItemAsync(L"xbox"));
				if (xboxItem == nullptr || !xboxItem->IsOfType(Windows::Storage::StorageItemTypes::Folder))
					continue;

				auto xboxFolder = safe_cast<Windows::Storage::StorageFolder^>(xboxItem);
				auto modsItem = WaitOp(xboxFolder->TryGetItemAsync(L"mods"));
				Windows::Storage::StorageFolder^ modsFolder = nullptr;
				if (modsItem != nullptr && modsItem->IsOfType(Windows::Storage::StorageItemTypes::Folder)) {
					modsFolder = safe_cast<Windows::Storage::StorageFolder^>(modsItem);
				} else {
					modsFolder = WaitOp(xboxFolder->CreateFolderAsync(L"mods", Windows::Storage::CreationCollisionOption::OpenIfExists));
				}
				if (modsFolder == nullptr) continue;

				// 1. If direct Win32 directory enumeration works on this USB path, use it directly with zero copy!
				if (xboxFolder->Path != nullptr && xboxFolder->Path->Length() > 0 &&
					modsFolder->Path != nullptr && CanWin32EnumDir(modsFolder->Path->Data())) {
					resolvedRoot = WideToUtf8Slash(xboxFolder->Path->Data());
					return;
				}

				// 2. Otherwise mirror xbox/mods through WinRT removableStorage broker into LocalCacheFolder
				auto cacheRoot = Windows::Storage::ApplicationData::Current->LocalCacheFolder;
				auto usbRoot = WaitOp(cacheRoot->CreateFolderAsync(L"usb_mods", Windows::Storage::CreationCollisionOption::OpenIfExists));
				auto dstXbox = WaitOp(usbRoot->CreateFolderAsync(L"xbox", Windows::Storage::CreationCollisionOption::OpenIfExists));
				auto dstMods = WaitOp(dstXbox->CreateFolderAsync(L"mods", Windows::Storage::CreationCollisionOption::OpenIfExists));
				if (dstXbox != nullptr && dstMods != nullptr) {
					MirrorStorageFolder(modsFolder, dstMods, 0);
					if (dstXbox->Path != nullptr && dstXbox->Path->Length() > 0) {
						resolvedRoot = WideToUtf8Slash(dstXbox->Path->Data());
						return;
					}
				}
			}
		} catch (...) {}
	});
	worker.join();
	return resolvedRoot;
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
	private static var _usbXboxRoot:String = null;
	private static var _lastBrokerCheckTime:Float = -999.0;
	private static final _usbDriveOrder:Array<String> = [
		'E', 'D', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M',
		'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z'
	];

	private static function probeBrokerUSBMods():String
	{
		return untyped __cpp__('::String(psych_uwp_usb::ProbeAndSyncRemovableXboxMods().c_str())');
	}

	public static function refreshUSBModsRoot(allowBrokerFallback:Bool = false):String
	{
		for (drv in _usbDriveOrder)
		{
			final xboxDir:String = drv + ':/xbox';
			final modsDir:String = xboxDir + '/mods';
			try
			{
				if (FileSystem.exists(modsDir) && FileSystem.isDirectory(modsDir))
				{
					FileSystem.readDirectory(modsDir);
					_usbXboxRoot = xboxDir + '/';
					return _usbXboxRoot;
				}
				if (FileSystem.exists(xboxDir) && FileSystem.isDirectory(xboxDir))
				{
					FileSystem.createDirectory(modsDir);
					FileSystem.readDirectory(modsDir);
					_usbXboxRoot = xboxDir + '/';
					return _usbXboxRoot;
				}
			}
			catch (e:Dynamic) {}
		}

		final nowSec:Float = haxe.Timer.stamp();
		if (allowBrokerFallback && (nowSec - _lastBrokerCheckTime >= 2.5))
		{
			_lastBrokerCheckTime = nowSec;
			final brokerRoot:String = probeBrokerUSBMods();
			if (brokerRoot != null && brokerRoot.length > 0)
			{
				_usbXboxRoot = brokerRoot;
				return _usbXboxRoot;
			}
		}

		// No USB drive with xbox/mods currently connected: point to non-mounted path so internal storage is never used
		_usbXboxRoot = 'Z:/xbox_usb_not_connected/xbox/';
		return _usbXboxRoot;
	}

	public static function getExternalStorageDirectory():String
	{
		if (_usbXboxRoot == null)
			refreshUSBModsRoot(true);
		return _usbXboxRoot;
	}

	public static function getModsListPath():String
	{
		final localList:String = getStorageDirectory() + 'modsList.txt';
		try
		{
			final usbList:String = getExternalStorageDirectory() + 'modsList.txt';
			if (!FileSystem.exists(localList) && FileSystem.exists(usbList))
			{
				File.saveContent(localList, File.getContent(usbList));
			}
		}
		catch (e:Dynamic) {}
		return localList;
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
