#include <stdbool.h>

#define SDLCALL __cdecl
#ifdef _MSC_VER
#pragma warning(disable:4103)
#pragma warning(disable:4447)
#endif

#pragma pack(push,8)
extern "C" {
extern int SDLCALL SDL_WinRTRunApp(int (*mainFunction)(int, char **), void * reserved);
extern int SDLCALL SDL_SetHint(const char *name, const char *value);
}
#pragma pack(pop)

#include <hxcpp.h>
#include <wrl.h>

#ifdef main
#undef main
#endif
#ifndef __WINRT__
#define __WINRT__
#endif
#ifndef SDL_BUILDING_WINRT
#define SDL_BUILDING_WINRT 1
#endif

#define LIME_SDL
#define LIME_OPENGL
#define LIME_CAIRO
#define NATIVE_TOOLKIT_SDL_ANGLE

#ifndef SDL_WINRT_METADATA_FILE_AVAILABLE
#ifndef __cplusplus_winrt
#error Main.cpp must be compiled with /ZW, otherwise build errors due to missing .winmd files can occur.
#endif
#endif

extern "C" const char *hxRunLibrary();
extern "C" void hxcpp_set_top_of_stack();
::foreach ndlls::::if (registerStatics)::
extern "C" int ::nameSafe::_register_prims();::end::::end::

int _main(int argc, char *argv[])
{
	// Ensure Current Working Directory is Package.Current.InstalledLocation on Xbox Series X|S so relative 'assets/...' and 'manifest/...' paths resolve
	try
	{
		Windows::DC::Storage::DC::StorageFolder^ installDir = Windows::DC::ApplicationModel::DC::Package::DC::Current->InstalledLocation;
		if (installDir != nullptr)
		{
			SetCurrentDirectoryW(installDir->Path->Data());
		}
	}
	catch (...) {}

	// Configure Xbox Series X|S CoreWindow to use full edge-to-edge TV bounds without overscan borders
	try
	{
		Windows::DC::UI::DC::ViewManagement::DC::ApplicationView::DC::GetForCurrentView()->SetDesiredBoundsMode(
			Windows::DC::UI::DC::ViewManagement::DC::ApplicationViewBoundsMode::DC::UseCoreWindow
		);
	}
	catch (...) {}

	try
	{
		hxcpp_set_top_of_stack();
		::foreach ndlls::::if (registerStatics)::
		::nameSafe::_register_prims();::end::::end::

		const char *err = hxRunLibrary();
		if (err)
		{
			OutputDebugStringA("PsychEngineUWP Haxe Runtime Error: ");
			OutputDebugStringA(err);
			OutputDebugStringA("\n");
		}
	}
	catch (Dynamic e)
	{
		OutputDebugStringA("PsychEngineUWP Unhandled Dynamic Exception in _main\n");
		return -1;
	}
	return 0;
}

int CALLBACK WinMain(HINSTANCE, HINSTANCE, LPSTR, int)
{
	// Prevent Xbox controller 'B' button (SystemNavigationManager::BackRequested) from suspending/exiting app to Xbox Dashboard
	SDL_SetHint("SDL_WINRT_HANDLE_BACK_BUTTON", "1");

	// Disable Xbox UWP 200% layout scaling so Direct3D11/ANGLE renders crisp native 1080p/4K
	try
	{
		Windows::DC::UI::DC::ViewManagement::DC::ApplicationViewScaling::DC::TrySetDisableLayoutScaling(true);
	}
	catch (...) {}

	SDL_WinRTRunApp(_main, NULL);
	return 0;
}
