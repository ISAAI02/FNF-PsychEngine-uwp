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

import haxe.ds.Map;
import haxe.Json;
import haxe.io.Path;
import openfl.utils.Assets;
import flixel.util.FlxSave;

/**
 * ...
 * @author: Karim Akra
 */
class MobileData
{
	public static var actionModes:Map<String, TouchButtonsData> = new Map();
	public static var dpadModes:Map<String, TouchButtonsData> = new Map();
	public static var extraActions:Map<String, ExtraActions> = new Map();

	public static inline var MAX_MODE:Int = 7;
	public static var mode(get, set):Int;
	public static var forcedMode:Null<Int>;
	public static var save:FlxSave;

	public static function init()
	{
		save = new FlxSave();
		save.bind('MobileControls', CoolUtil.getSavePath());

		readDirectory(Paths.getSharedPath('mobile/DPadModes'), dpadModes);
		readDirectory(Paths.getSharedPath('mobile/ActionModes'), actionModes);
		#if MODS_ALLOWED
		for (folder in Mods.directoriesWithFile(Paths.getSharedPath(), 'mobile/'))
		{
			readDirectory(Path.join([folder, 'DPadModes']), dpadModes);
			readDirectory(Path.join([folder, 'ActionModes']), actionModes);
		}
		#end

		for (data in ExtraActions.createAll())
			extraActions.set(data.getName(), data);
	}

	public static function setTouchPadCustom(touchPad:TouchPad):Void
	{
		if (save.data.buttons == null)
		{
			save.data.buttons = new Array();
			for (buttons in touchPad)
				save.data.buttons.push(FlxPoint.get(buttons.x, buttons.y));
		}
		else
		{
			var tempCount:Int = 0;
			for (buttons in touchPad)
			{
				save.data.buttons[tempCount] = FlxPoint.get(buttons.x, buttons.y);
				tempCount++;
			}
		}

		save.flush();
	}

	public static function getTouchPadCustom(touchPad:TouchPad):TouchPad
	{
		var tempCount:Int = 0;

		if (save.data.buttons == null)
			return touchPad;

		for (buttons in touchPad)
		{
			if (save.data.buttons[tempCount] != null)
			{
				buttons.x = save.data.buttons[tempCount].x;
				buttons.y = save.data.buttons[tempCount].y;
			}
			tempCount++;
		}

		return touchPad;
	}

	public static function setButtonsColors(buttonsInstance:Dynamic):Dynamic
	{
		// Dynamic Controls Color
		var data:Dynamic;
		if (ClientPrefs.data.dynamicColors)
			data = ClientPrefs.data;
		else
			data = ClientPrefs.defaultData;

		if (Std.isOfType(buttonsInstance, Hitbox))
		{
			var hb:Hitbox = cast buttonsInstance;
			hb.applyButtonColors(data.arrowRGB);
			return buttonsInstance;
		}

		for (i => button in [
			buttonsInstance.buttonLeft,
			buttonsInstance.buttonDown,
			buttonsInstance.buttonUp,
			buttonsInstance.buttonRight])
		{
			button.color = data.arrowRGB[i][0];
			button.label.color = data.arrowRGB[i][0];
			button.label.updateColorTransform();
		}

		return buttonsInstance;
	}

	public static function readDirectory(folder:String, map:Dynamic)
	{
		folder = folder.contains(':') ? folder.split(':')[1] : folder;
		var normalizedFolder:String = Path.removeTrailingSlashes(folder.replace('\\', '/'));

		// 1. Always load built-in modes from internal APK/OpenFL Assets first as a guaranteed base
		for (assetFile in Assets.list())
		{
			var assetNoLib:String = assetFile.contains(':') ? assetFile.split(':')[1] : assetFile;
			if (assetNoLib.startsWith(normalizedFolder + '/') && Path.extension(assetNoLib).toLowerCase() == 'json')
			{
				try
				{
					var str:String = Assets.getText(assetFile);
					if (str != null && str.trim().length > 0)
					{
						var json:TouchButtonsData = cast Json.parse(str);
						var mapKey:String = Path.withoutDirectory(Path.withoutExtension(assetNoLib));
						map.set(mapKey, json);
					}
				}
				catch (e:Dynamic)
				{
					trace('Error parsing internal mobile data "$assetFile": $e');
				}
			}
		}

		// 2. Override or extend with external/modded files on disk if present
		#if MODS_ALLOWED
		if (FileSystem.exists(folder) && FileSystem.isDirectory(folder))
		{
			for (file in FileSystem.readDirectory(folder))
			{
				var fileWithNoLib:String = file.contains(':') ? file.split(':')[1] : file;
				if (Path.extension(fileWithNoLib).toLowerCase() == 'json')
				{
					var fullPath:String = Path.join([folder, Path.withoutDirectory(file)]);
					try
					{
						if (FileSystem.exists(fullPath) && !FileSystem.isDirectory(fullPath))
						{
							var str:String = File.getContent(fullPath);
							if (str != null && str.trim().length > 0)
							{
								var json:TouchButtonsData = cast Json.parse(str);
								var mapKey:String = Path.withoutDirectory(Path.withoutExtension(fileWithNoLib));
								map.set(mapKey, json);
							}
						}
					}
					catch (e:Dynamic)
					{
						trace('Error parsing external mobile data "$fullPath": $e');
					}
				}
			}
		}
		#end
	}

	public static function parseMode(input:Dynamic):Int
	{
		if (input == null)
			return -1;

		if (Std.isOfType(input, Int) || Std.isOfType(input, Float))
		{
			var num:Int = Std.int(input);
			return (num >= 0 && num <= MAX_MODE) ? num : -1;
		}

		if (Std.isOfType(input, String))
		{
			var raw:String = (cast input : String).trim().toLowerCase();
			if (raw.length == 0)
				return -1;

			var parsedInt:Null<Int> = Std.parseInt(raw);
			if (parsedInt != null && Std.string(parsedInt) == raw)
				return (parsedInt >= 0 && parsedInt <= MAX_MODE) ? parsedInt : -1;

			var normalized:String = raw.replace('_', '-').replace(' ', '-');
			while (normalized.contains('--'))
				normalized = normalized.replace('--', '-');

			switch (normalized)
			{
				case 'pad-right' | 'right' | 'right-full' | 'dpad-right':
					return 0;
				case 'pad-left' | 'left' | 'left-full' | 'dpad-left':
					return 1;
				case 'pad-custom' | 'custom' | 'dpad-custom':
					return 2;
				case 'hitbox' | 'hit-box' | 'four-lanes' | 'fourlanes':
					return 3;
				case 'v-slice' | 'vslice' | 'v-siled' | 'vsiled' | 'v-slied' | 'vslied' | 'fnf-mobile' | 'arrows':
					return 4;
				case 'double-thumb-triangle' | 'thumb-triangle' | 'triangle':
					return 5;
				case 'double-thumb-square' | 'thumb-square' | 'square':
					return 6;
				case 'double-thumb-dpad' | 'thumb-dpad' | 'double-dpad':
					return 7;
			}
		}

		return -1;
	}

	public static function modeToString(?modeValue:Null<Int>):String
	{
		var m:Int = (modeValue != null) ? modeValue : mode;
		return switch (m)
		{
			case 0: 'pad-right';
			case 1: 'pad-left';
			case 2: 'pad-custom';
			case 3: 'hitbox';
			case 4: 'v-slice';
			case 5: 'double-thumb-triangle';
			case 6: 'double-thumb-square';
			case 7: 'double-thumb-dpad';
			default: 'none';
		};
	}

	static function set_mode(mode:Int = 3)
	{
		save.data.mobileControlsMode = mode;
		save.flush();
		return mode;
	}

	static function get_mode():Int
	{
		if (forcedMode != null)
			return forcedMode;

		if (save.data.mobileControlsMode == null)
		{
			save.data.mobileControlsMode = 3;
			save.flush();
		}

		return save.data.mobileControlsMode;
	}
}

typedef TouchButtonsData =
{
	buttons:Array<ButtonsData>
}

typedef ButtonsData =
{
	button:String, // what TouchButton should be used, must be a valid TouchButton var from TouchPad as a string.
	graphic:String, // the graphic of the button, usually can be located in the TouchPad xml .
	x:Float, // the button's X position on screen.
	y:Float, // the button's Y position on screen.
	color:String // the button color, default color is white.
}

enum ExtraActions
{
	SINGLE;
	DOUBLE;
	NONE;
}
