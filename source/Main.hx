package;

import debug.FPSCounter;
import backend.Highscore;
import flixel.FlxGame;
import openfl.Lib;
import openfl.display.Sprite;
import openfl.events.Event;
import openfl.display.StageScaleMode;
import lime.app.Application;
import states.TitleState;
#if HSCRIPT_ALLOWED
import crowplexus.iris.Iris;
import psychlua.HScript.HScriptInfos;
#end
import openfl.events.KeyboardEvent;
import lime.system.System as LimeSystem;

#if (linux || mac)
import lime.graphics.Image;
#end
import backend.Highscore;

// NATIVE API STUFF, YOU CAN IGNORE THIS AND SCROLL //
#if (linux && !debug)
@:cppInclude('./external/gamemode_client.h')
@:cppFileCode('#define GAMEMODE_AUTO')
#end
#if (cpp && winrt)
@:cppFileCode('
#include <Windows.h>
static void psych_uwp_boost_main_thread() {
	SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_ABOVE_NORMAL);
}
')
#end

// // // // // // // // //
class Main extends Sprite
{
	public static final game = {
		width: 1280, // WINDOW width
		height: 720, // WINDOW height
		initialState: TitleState, // initial game state
		framerate: 60, // default framerate
		skipSplash: true, // if the default flixel splash screen should be skipped
		startFullscreen: #if winrt true #else false #end // start fullscreen on Xbox Series / UWP
	};

	public static var fpsVar:FPSCounter;

	public static final platform:String = #if winrt "Xbox / UWP" #else "PCs" #end;

	// You can pretty much ignore everything from here on - your code should go in your states.

	public static function main():Void
	{
		Lib.current.addChild(new Main());
		#if cpp
		cpp.NativeGc.enable(true);
		#if winrt
		untyped __cpp__('psych_uwp_boost_main_thread()');
		cpp.NativeGc.setMinimumWorkingMemory(256 * 1024 * 1024);
		cpp.NativeGc.setMinimumFreeSpace(64 * 1024 * 1024);
		cpp.NativeGc.setTargetFreeSpacePercentage(100);
		#end
		#elseif hl
		hl.Gc.enable(true);
		#end
	}

	public function new()
	{
		super();
		#if winrt
		lime.utils.Log.throwErrors = false;
		#end
		backend.CrashHandler.init();

		#if (cpp && windows && !winrt)
		backend.Native.fixScaling();
		#end

		#if VIDEOS_ALLOWED
		hxvlc.util.Handle.initAsync(null, function(success:Bool):Void
		{
			if (success)
				trace('[HXVLC] LibVLC instance initialized!');
			else
				trace('[HXVLC] LibVLC instance failed to initialize!');
		});
		#end

		#if winrt
		Paths.resetModRamCache();
		StorageUtil.startInitialUSBModsLoad();
		#else
		#if LUA_ALLOWED
		Mods.pushGlobalMods();
		#end
		Mods.loadTopMod();
		#end

		FlxG.save.bind('funkin', CoolUtil.getSavePath());
		Highscore.load();

		#if HSCRIPT_ALLOWED
		Iris.warn = function(x, ?pos:haxe.PosInfos) {
			Iris.logLevel(WARN, x, pos);
			var newPos:HScriptInfos = cast pos;
			if (newPos.showLine == null) newPos.showLine = true;
			var msgInfo:String = (newPos.funcName != null ? '(${newPos.funcName}) - ' : '')  + '${newPos.fileName}:';
			#if LUA_ALLOWED
			if (newPos.isLua == true) {
				msgInfo += 'HScript:';
				newPos.showLine = false;
			}
			#end
			if (newPos.showLine == true) {
				msgInfo += '${newPos.lineNumber}:';
			}
			msgInfo += ' $x';
			if (PlayState.instance != null)
				PlayState.instance.addTextToDebug('WARNING: $msgInfo', FlxColor.YELLOW);
		}
		Iris.error = function(x, ?pos:haxe.PosInfos) {
			Iris.logLevel(ERROR, x, pos);
			var newPos:HScriptInfos = cast pos;
			if (newPos.showLine == null) newPos.showLine = true;
			var msgInfo:String = (newPos.funcName != null ? '(${newPos.funcName}) - ' : '')  + '${newPos.fileName}:';
			#if LUA_ALLOWED
			if (newPos.isLua == true) {
				msgInfo += 'HScript:';
				newPos.showLine = false;
			}
			#end
			if (newPos.showLine == true) {
				msgInfo += '${newPos.lineNumber}:';
			}
			msgInfo += ' $x';
			if (PlayState.instance != null)
				PlayState.instance.addTextToDebug('ERROR: $msgInfo', FlxColor.RED);
		}
		Iris.fatal = function(x, ?pos:haxe.PosInfos) {
			Iris.logLevel(FATAL, x, pos);
			var newPos:HScriptInfos = cast pos;
			if (newPos.showLine == null) newPos.showLine = true;
			var msgInfo:String = (newPos.funcName != null ? '(${newPos.funcName}) - ' : '')  + '${newPos.fileName}:';
			#if LUA_ALLOWED
			if (newPos.isLua == true) {
				msgInfo += 'HScript:';
				newPos.showLine = false;
			}
			#end
			if (newPos.showLine == true) {
				msgInfo += '${newPos.lineNumber}:';
			}
			msgInfo += ' $x';
			if (PlayState.instance != null)
				PlayState.instance.addTextToDebug('FATAL: $msgInfo', 0xFFBB0000);
		}
		#end

		#if LUA_ALLOWED Lua.set_callbacks_function(cpp.Callable.fromStaticFunction(psychlua.CallbackHandler.call)); #end
		Controls.instance = new Controls();
		ClientPrefs.loadDefaultKeys();
		#if ACHIEVEMENTS_ALLOWED Achievements.load(); #end
		addChild(new FlxGame(game.width, game.height, game.initialState, game.framerate, game.framerate, game.skipSplash, game.startFullscreen));

		#if winrt
		setupFullscreenStartupSplash();
		#end

		fpsVar = new FPSCounter(#if winrt 28, 20 #else 10, 3 #end, 0xFFFFFF);
		addChild(fpsVar);
		Lib.current.stage.align = "tl";
		Lib.current.stage.scaleMode = StageScaleMode.NO_SCALE;
		if(fpsVar != null) {
			fpsVar.visible = ClientPrefs.data.showFPS;
		}

		#if (linux || mac) // fix the app icon not showing up on the Linux Panel / Mac Dock
		var icon = Image.fromFile("icon.png");
		Lib.current.stage.window.setIcon(icon);
		#end

		#if html5
		FlxG.autoPause = false;
		FlxG.mouse.visible = false;
		#elseif winrt
		FlxG.autoPause = false;
		FlxG.mouse.visible = false;
		HapticUtil.init();
		FlxG.signals.preStateSwitch.add(function()
		{
			HapticUtil.stop(false);
		});
		if (Application.current != null && Application.current.window != null)
		{
			Application.current.window.onFocusOut.add(function()
			{
				HapticUtil.stop(false);
				StorageUtil.setUSBKeepAliveMode(0);
			});
			Application.current.window.onFocusIn.add(function()
			{
				StorageUtil.setUSBKeepAliveMode(Std.isOfType(FlxG.state, states.PlayState) ? 2 : 1);
				StorageUtil.triggerUSBKeepAlivePulse();
			});
			Application.current.window.onClose.add(function()
			{
				HapticUtil.stop(true);
				StorageUtil.clearUSBModsCacheOnExit();
			});
		}
		#end

		FlxG.fixedTimestep = false;
		FlxG.game.focusLostFramerate = #if winrt 120 #else 60 #end;
		#if web
		FlxG.keys.preventDefaultKeys.push(TAB);
		#else
		FlxG.keys.preventDefaultKeys = [TAB];
		#end

		#if DISCORD_ALLOWED
		DiscordClient.prepare();
		#end
		
		#if (desktop && !winrt) FlxG.stage.addEventListener(KeyboardEvent.KEY_UP, toggleFullScreen); #end

		Application.current.window.vsync = ClientPrefs.data.vsync;

		// shader coords fix
		FlxG.signals.gameResized.add(function (w, h) {
			if(fpsVar != null)
				fpsVar.positionFPS(#if winrt 28, 20 #else 10, 3 #end, Math.min(w / FlxG.width, h / FlxG.height));
		     if (FlxG.cameras != null) {
			   for (cam in FlxG.cameras.list) {
				if (cam != null && cam.filters != null)
					resetSpriteCache(cam.flashSprite);
			   }
			}

			if (FlxG.game != null)
			resetSpriteCache(FlxG.game);
		});
	}

	static function resetSpriteCache(sprite:Sprite):Void {
		@:privateAccess {
		        sprite.__cacheBitmap = null;
			sprite.__cacheBitmapData = null;
		}
	}

	function toggleFullScreen(event:KeyboardEvent) {
		if (Controls.instance.justReleased('fullscreen'))
			FlxG.fullscreen = !FlxG.fullscreen;
	}

	#if winrt
	var _startupSplash:openfl.display.Bitmap = null;
	var _startupSplashStart:Float = 0;

	function setupFullscreenStartupSplash():Void
	{
		try
		{
			var bmd = openfl.utils.Assets.getBitmapData('assets/embed/images/superHeroSplash.png', false);
			if (bmd == null)
				return;

			_startupSplash = new openfl.display.Bitmap(bmd, AUTO, true);
			_startupSplashStart = haxe.Timer.stamp();
			addChild(_startupSplash);
			layoutFullscreenStartupSplash();

			if (Lib.current != null && Lib.current.stage != null)
			{
				Lib.current.stage.addEventListener(Event.RESIZE, onStartupSplashResize);
				Lib.current.stage.addEventListener(Event.ENTER_FRAME, onStartupSplashFrame);
			}
		}
		catch (e:Dynamic) {}
	}

	function layoutFullscreenStartupSplash():Void
	{
		if (_startupSplash == null || _startupSplash.bitmapData == null)
			return;
		var sw:Float = (Lib.current != null && Lib.current.stage != null && Lib.current.stage.stageWidth > 0) ? Lib.current.stage.stageWidth : 1280.0;
		var sh:Float = (Lib.current != null && Lib.current.stage != null && Lib.current.stage.stageHeight > 0) ? Lib.current.stage.stageHeight : 720.0;
		var bw:Float = _startupSplash.bitmapData.width;
		var bh:Float = _startupSplash.bitmapData.height;
		if (bw <= 0 || bh <= 0)
			return;

		var scale:Float = Math.max(sw / bw, sh / bh);
		_startupSplash.scaleX = scale;
		_startupSplash.scaleY = scale;
		_startupSplash.x = (sw - (bw * scale)) * 0.5;
		_startupSplash.y = (sh - (bh * scale)) * 0.5;
	}

	function onStartupSplashResize(_:Event):Void
	{
		layoutFullscreenStartupSplash();
	}

	function onStartupSplashFrame(_:Event):Void
	{
		if (_startupSplash == null)
		{
			if (Lib.current != null && Lib.current.stage != null)
			{
				Lib.current.stage.removeEventListener(Event.RESIZE, onStartupSplashResize);
				Lib.current.stage.removeEventListener(Event.ENTER_FRAME, onStartupSplashFrame);
			}
			return;
		}

		layoutFullscreenStartupSplash();
		final age:Float = haxe.Timer.stamp() - _startupSplashStart;
		if (age < 1.35)
			return;

		final fadeT:Float = (age - 1.35) / 0.45;
		if (fadeT < 1.0)
		{
			_startupSplash.alpha = 1.0 - fadeT;
			return;
		}

		if (Lib.current != null && Lib.current.stage != null)
		{
			Lib.current.stage.removeEventListener(Event.RESIZE, onStartupSplashResize);
			Lib.current.stage.removeEventListener(Event.ENTER_FRAME, onStartupSplashFrame);
		}
		if (_startupSplash.parent != null)
			_startupSplash.parent.removeChild(_startupSplash);
		if (_startupSplash.bitmapData != null)
			_startupSplash.bitmapData.dispose();
		_startupSplash = null;
	}
	#end
}
