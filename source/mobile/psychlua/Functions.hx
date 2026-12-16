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

package mobile.psychlua;

#if LUA_ALLOWED
import psychlua.FunkinLua;

/**
 * Xbox UWP Haptics callbacks + zero-allocation no-op stubs for mobile-ported Lua mods.
 */
class MobileFunctions
{
	public static function implement(funk:FunkinLua)
	{
		var lua:State = funk.lua;
		Lua_helper.add_callback(lua, 'mobileC', false);

		Lua_helper.add_callback(lua, 'mobileControlsMode', () -> 'NONE');
		Lua_helper.add_callback(lua, 'getMobileControlsMode', () -> 'NONE');
		Lua_helper.add_callback(lua, 'getMobileControlsID', () -> -1);

		var switchPadNoop = (_:Dynamic) -> false;
		Lua_helper.add_callback(lua, 'setMobileControlsMode', switchPadNoop);
		Lua_helper.add_callback(lua, 'changeMobileControls', switchPadNoop);
		Lua_helper.add_callback(lua, 'setMobilePad', switchPadNoop);

		Lua_helper.add_callback(lua, "extraButtonPressed", (_:String) -> false);
		Lua_helper.add_callback(lua, "extraButtonJustPressed", (_:String) -> false);
		Lua_helper.add_callback(lua, "extraButtonJustReleased", (_:String) -> false);
		Lua_helper.add_callback(lua, "extraButtonReleased", (_:String) -> false);

		Lua_helper.add_callback(lua, "vibrate", (?duration:Null<Float>, ?period:Null<Float>, ?amplitude:Null<Float>) ->
		{
			HapticUtil.vibrateLegacy(duration, period, amplitude);
		});

		Lua_helper.add_callback(lua, "vibrateHaptics", (?duration:Null<Float>, ?amplitude:Null<Float>, ?period:Null<Float>, ?sharpness:Null<Float>) ->
		{
			var dur:Float = (duration != null) ? duration : 0.1;
			var amp:Float = (amplitude != null) ? amplitude : 0.5;
			var per:Float = (period != null) ? period : 0.0;
			var shp:Float = (sharpness != null) ? sharpness : 0.5;
			HapticUtil.vibrate(per, dur, amp, shp, false);
		});

		Lua_helper.add_callback(lua, "setHapticsIntensity", (?intensity:Null<Float>) ->
		{
			if (intensity != null)
				ClientPrefs.data.hapticsIntensity = FlxMath.bound(intensity, 0.0, 1.0);
		});

		Lua_helper.add_callback(lua, "getHapticsIntensity", () -> ClientPrefs.data.hapticsIntensity);

		Lua_helper.add_callback(lua, "setGripVibrationIntensity", (?intensity:Null<Float>) ->
		{
			if (intensity != null)
				ClientPrefs.data.gripVibrationIntensity = FlxMath.bound(intensity, 0.0, 1.0);
		});

		Lua_helper.add_callback(lua, "getGripVibrationIntensity", () -> ClientPrefs.data.gripVibrationIntensity);

		Lua_helper.add_callback(lua, "addTouchPad", (_:String, _:String, ?_:Bool = false, ?_:Int = -1) -> {});
		Lua_helper.add_callback(lua, "removeTouchPad", () -> {});
		Lua_helper.add_callback(lua, "addTouchPadCamera", () -> {});

		Lua_helper.add_callback(lua, "touchPadJustPressed", (_:Dynamic) -> false);
		Lua_helper.add_callback(lua, "touchPadPressed", (_:Dynamic) -> false);
		Lua_helper.add_callback(lua, "touchPadJustReleased", (_:Dynamic) -> false);
		Lua_helper.add_callback(lua, "touchPadReleased", (_:Dynamic) -> false);

		Lua_helper.add_callback(lua, "touchJustPressed", () -> false);
		Lua_helper.add_callback(lua, "touchPressed", () -> false);
		Lua_helper.add_callback(lua, "touchJustReleased", () -> false);
		Lua_helper.add_callback(lua, "touchReleased", () -> false);
		Lua_helper.add_callback(lua, "touchPressedObject", (_:String, ?_:String) -> false);
		Lua_helper.add_callback(lua, "touchJustPressedObject", (_:String, ?_:String) -> false);
		Lua_helper.add_callback(lua, "touchJustReleasedObject", (_:String, ?_:String) -> false);
		Lua_helper.add_callback(lua, "touchReleasedObject", (_:String, ?_:String) -> false);
		Lua_helper.add_callback(lua, "touchPressedObjectComplex", (_:String, ?_:String) -> false);
		Lua_helper.add_callback(lua, "touchJustPressedObjectComplex", (_:String, ?_:String) -> false);
		Lua_helper.add_callback(lua, "touchJustReleasedObjectComplex", (_:String, ?_:String) -> false);
		Lua_helper.add_callback(lua, "touchReleasedObjectComplex", (_:String, ?_:String) -> false);
		Lua_helper.add_callback(lua, "touchOverlapsObject", (_:String, ?_:String) -> false);
		Lua_helper.add_callback(lua, "touchOverlapsObjectComplex", (_:String, ?_:String) -> false);
	}

	public static function getMobileControlsAsString():String
	{
		return 'NONE';
	}
}
#end
