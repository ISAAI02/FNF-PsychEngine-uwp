package debug;

import flixel.FlxG;
import openfl.Lib;
import haxe.Timer;
import openfl.text.TextField;
import openfl.text.TextFormat;
import openfl.system.System as OpenFlSystem;
import lime.system.System as LimeSystem;

/**
	The FPS class provides an easy-to-use monitor to display
	the current frame rate of an OpenFL project
**/
#if (cpp && !winrt)
#if windows
@:cppFileCode('#include <windows.h>')
#elseif (ios || mac)
@:cppFileCode('#include <mach-o/arch.h>')
#else
@:headerInclude('sys/utsname.h')
#end
#elseif (cpp && winrt)
@:cppFileCode('
#include <Windows.h>
#include <gamingdeviceinformation.h>
#include <string>
#include <cstdlib>
static std::string detectUwpOsName()
{
	GAMING_DEVICE_MODEL_INFORMATION info = {};
	if (SUCCEEDED(GetGamingDeviceModelInformation(&info)) && info.vendorId == 0xC2EC5032u)
	{
		switch ((uint32_t)info.deviceId)
		{
			case 0x2F7A3DFFu: return "Xbox Series X";
			case 0xDE8A5661u: return "Xbox Series X DevKit";
			case 0x1D27FABBu: return "Xbox Series S";
			case 0x5AD617C7u:
			case 0x10F7CDE3u: return "Xbox One X";
			case 0x2A7361D9u: return "Xbox One S";
			case 0x768BAE26u: return "Xbox One";
			default: break;
		}
	}
	try {
		auto vi = Windows::System::Profile::AnalyticsInfo::VersionInfo;
		if (vi != nullptr && vi->DeviceFamily != nullptr) {
			std::wstring fam = vi->DeviceFamily->Data();
			if (fam == L"Windows.Xbox") {
				return "Xbox";
			}
			if (vi->DeviceFamilyVersion != nullptr) {
				uint64_t v = _wcstoui64(vi->DeviceFamilyVersion->Data(), nullptr, 10);
				uint32_t build = (uint32_t)((v >> 16) & 0xFFFFu);
				return (build >= 22000u) ? "Windows 11" : "Windows 10";
			}
		}
	} catch (...) {}
	return "Windows UWP";
}
')
#end
class FPSCounter extends TextField
{
	/**
		The current frame rate, expressed using frames-per-second
	**/
	public var currentFPS(default, null):Int;

	/**
		The current memory usage (WARNING: this is NOT your total program memory usage, rather it shows the garbage collector memory)
	**/
	public var memoryMegas(get, never):Float;

	@:noCompletion private var times:Array<Float>;
	@:noCompletion private var lastFramerateUpdateTime:Float;
	@:noCompletion private var updateTime:Int;
	@:noCompletion private var framesCount:Int;
	@:noCompletion private var prevTime:Int;

	public var os:String = '';

	public function new(x:Float = 10, y:Float = 10, color:Int = 0x000000)
	{
		super();

		#if !officialBuild
		#if winrt
		os = '\nOS: ' + getUwpOsName() #if cpp + ' ${getArch() != "Unknown" ? getArch() : ""}' #end;
		#else
		if (LimeSystem.platformName == LimeSystem.platformVersion || LimeSystem.platformVersion == null)
			os = '\nOS: ${LimeSystem.platformName}' #if cpp + ' ${getArch() != 'Unknown' ? getArch() : ''}' #end;
		else
			os = '\nOS: ${LimeSystem.platformName}' #if cpp + ' ${getArch() != 'Unknown' ? getArch() : ''}' #end + ' - ${LimeSystem.platformVersion}';
		#end
		#end

		positionFPS(x, y);

		currentFPS = 0;
		selectable = false;
		mouseEnabled = false;
		var fpsFont:String = "_sans";
		try
		{
			var embeddedFont = openfl.utils.Assets.getFont("assets/fonts/vcr.ttf");
			if (embeddedFont != null && embeddedFont.fontName != null)
			{
				fpsFont = embeddedFont.fontName;
				embedFonts = true;
			}
		}
		catch (e:Dynamic) {}
		defaultTextFormat = new TextFormat(fpsFont, #if winrt 16 #else 14 #end, color);
		autoSize = LEFT;
		multiline = true;
		text = "FPS: ";

		times = [];
		lastFramerateUpdateTime = Timer.stamp();
		prevTime = Lib.getTimer();
		updateTime = prevTime + 500;
	}


	public dynamic function updateText():Void // so people can override it in hscript
	{
		text = 
		'FPS: $currentFPS' + 
		'\nMemory: ${flixel.util.FlxStringUtil.formatBytes(memoryMegas)}' +
		os;

		textColor = 0xFFFFFFFF;
		if (currentFPS < FlxG.stage.window.frameRate * 0.5)
			textColor = 0xFFFF0000;
	}

	var deltaTimeout:Float = 0.0;
	private override function __enterFrame(deltaTime:Float):Void
	{
		#if winrt
		if (FlxG.fixedTimestep)
			FlxG.fixedTimestep = false;
		if (FlxG.stage != null && FlxG.stage.window != null && FlxG.stage.window.frameRate != ClientPrefs.data.framerate)
			ClientPrefs.applyFramerate();

		final now:Float = haxe.Timer.stamp() * 1000;
		times.push(now);
		while (times.length > 0 && times[0] < now - 1000)
			times.shift();
		if (deltaTimeout < 50)
		{
			deltaTimeout += deltaTime;
			return;
		}

		currentFPS = times.length < FlxG.updateFramerate ? times.length : FlxG.updateFramerate;
		if (ClientPrefs.data.framerate == 120 && currentFPS >= 118)
			currentFPS = 120;
		else if (ClientPrefs.data.framerate == 60 && currentFPS == 59)
			currentFPS = 60;
		deltaTimeout = 0.0;
		updateText();
		return;
		#end
		if (ClientPrefs.data.fpsRework)
		{
			// Flixel keeps reseting this to 60 on focus gained
			if (FlxG.stage.window.frameRate != ClientPrefs.data.framerate && FlxG.stage.window.frameRate != FlxG.game.focusLostFramerate)
				FlxG.stage.window.frameRate = ClientPrefs.data.framerate;

			var currentTime = openfl.Lib.getTimer();
			framesCount++;

			if (currentTime >= updateTime)
			{
				var elapsed = currentTime - prevTime;
				currentFPS = Math.ceil((framesCount * 1000) / elapsed);
				framesCount = 0;
				prevTime = currentTime;
				updateTime = currentTime + 500;
			}

			// Set Update and Draw framerate to the current FPS every 1.5 second to prevent "slowness" issue
			if ((FlxG.updateFramerate >= currentFPS + 5 || FlxG.updateFramerate <= currentFPS - 5)
				&& haxe.Timer.stamp() - lastFramerateUpdateTime >= 1.5
				&& currentFPS >= 30)
			{
				FlxG.updateFramerate = FlxG.drawFramerate = currentFPS;
				lastFramerateUpdateTime = haxe.Timer.stamp();
			}
		}
		else
		{
			final now:Float = haxe.Timer.stamp() * 1000;
			times.push(now);
			while (times[0] < now - 1000)
				times.shift();
			// prevents the overlay from updating every frame, why would you need to anyways @crowplexus
			if (deltaTimeout < 50)
			{
				deltaTimeout += deltaTime;
				return;
			}

			currentFPS = times.length < FlxG.updateFramerate ? times.length : FlxG.updateFramerate;
			#if winrt
			if (ClientPrefs.data.framerate == 120 && currentFPS == 119)
				currentFPS = 120;
			#end
			deltaTimeout = 0.0;
		}

		updateText();
	}

	inline function get_memoryMegas():Float
		return cpp.vm.Gc.memInfo64(cpp.vm.Gc.MEM_INFO_USAGE);

	public inline function positionFPS(X:Float, Y:Float, ?scale:Float = 1){
		scaleX = scaleY = #if android (scale > 1 ? scale : 1) #else (scale < 1 ? scale : 1) #end;
		x = FlxG.game.x + X;
		y = FlxG.game.y + Y;
	}

	#if cpp
	#if (windows && !winrt)
	@:functionCode('
		SYSTEM_INFO osInfo;

		GetSystemInfo(&osInfo);

		switch(osInfo.wProcessorArchitecture)
		{
			case 9:
				return ::String("x86_64");
			case 5:
				return ::String("ARM");
			case 12:
				return ::String("ARM64");
			case 6:
				return ::String("IA-64");
			case 0:
				return ::String("x86");
			default:
				return ::String("Unknown");
		}
	')
	#elseif (ios || mac)
	@:functionCode('
		const NXArchInfo *archInfo = NXGetLocalArchInfo();
    	return ::String(archInfo == NULL ? "Unknown" : archInfo->name);
	')
	#elseif !winrt
	@:functionCode('
		struct utsname osInfo{};
		uname(&osInfo);
		return ::String(osInfo.machine);
	')
	#end
	@:noCompletion
	private function getUwpOsName():String
	{
		#if (cpp && winrt)
		return untyped __cpp__('::String(detectUwpOsName().c_str())');
		#else
		return "Windows UWP";
		#end
	}

	@:noCompletion
	private function getArch():String
	{
		#if HXCPP_ARM64
		return "ARM64";
		#elseif HXCPP_M64
		return "x86_64";
		#elseif HXCPP_M32
		return "x86";
		#else
		return "Unknown";
		#end
	}
	#end
}
