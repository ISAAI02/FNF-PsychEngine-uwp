package mobile.objects;

import openfl.display.BitmapData;
import openfl.display.Shape;
import openfl.display.Sprite;
import openfl.events.Event;
import openfl.geom.Matrix;
import openfl.Lib;
import lime.ui.Gamepad as LimeGamepad;

/**
 * Global listener that watches Headphone & Controller connect/disconnect events
 * and spawns Psych Engine Achievement-style popups on the right side of the screen.
 */
class DeviceNotifyManager
{
	public static var popups:Array<DeviceNotificationPopup> = [];

	static var _initialized:Bool = false;
	static var _lastCheckTime:Int = 0;
	static var _lastSoundTime:Int = -999;

	#if !android
	static var _desktopGamepads:Map<Int, String> = new Map<Int, String>();
	#end

	#if !android
	static function registerDesktopGamepad(gp:LimeGamepad):Void
	{
		if (gp == null)
			return;
		var id:Int = gp.id;
		var gpName:String = (gp.name != null && gp.name.trim().length > 0) ? gp.name.trim() : 'Controller';
		if (!_desktopGamepads.exists(id))
		{
			_desktopGamepads.set(id, gpName);
			showNotification(true, false, gpName);
		}
		gp.onDisconnect.add(function()
		{
			var oldName:String = _desktopGamepads.get(id);
			if (oldName != null)
			{
				_desktopGamepads.remove(id);
				showNotification(false, false, oldName);
			}
		});
	}
	#end

	public static function init():Void
	{
		if (_initialized)
			return;
		_initialized = true;
		_lastCheckTime = Lib.getTimer();

		#if !android
		for (gp in LimeGamepad.devices)
			registerDesktopGamepad(gp);
		LimeGamepad.onConnect.add(registerDesktopGamepad);
		#end

		if (FlxG.stage != null)
			FlxG.stage.addEventListener(Event.ENTER_FRAME, onEnterFrame);
	}

	static function onEnterFrame(e:Event):Void
	{
		var now:Int = Lib.getTimer();
		if (now - _lastCheckTime < 300)
			return;
		_lastCheckTime = now;

		#if android
		var rawEvents:String = BluetoothAudioUtil.pollDeviceEvents();
		if (rawEvents != null && rawEvents.length > 0)
		{
			BluetoothAudioUtil.refreshState();
			var lines:Array<String> = rawEvents.split('\n');
			for (line in lines)
			{
				if (line == null || line.trim().length == 0)
					continue;
				var parts:Array<String> = line.split('|');
				if (parts.length >= 3)
				{
					var connected:Bool = (parts[0] == '1');
					var isHeadphones:Bool = (parts[1] == 'HEADPHONES');
					var devName:String = parts[2].trim();
					showNotification(connected, isHeadphones, devName);
				}
			}
		}
		#end
	}

	public static function showNotification(connected:Bool, isHeadphones:Bool, deviceName:String):Void
	{
		if (FlxG.game == null)
			return;

		var now:Int = Lib.getTimer();
		if (Math.abs(now - _lastSoundTime) >= 100)
		{
			try
			{
				if (connected)
					FlxG.sound.play(Paths.sound('confirmMenu'), 0.55);
				else
					FlxG.sound.play(Paths.sound('cancelMenu'), 0.6);
			}
			catch (err:Dynamic) {}
			_lastSoundTime = now;
		}

		for (popup in popups)
		{
			if (popup != null)
				popup.intendedY += 150;
		}

		var newPop:DeviceNotificationPopup = new DeviceNotificationPopup(connected, isHeadphones, deviceName);
		popups.push(newPop);
	}
}

/**
 * Right-aligned notification card replicating Psych Engine's AchievementPopup (420x130, FlxEase.elasticOut).
 */
class DeviceNotificationPopup extends Sprite
{
	static inline var CARD_WIDTH:Float = 420;
	static inline var CARD_HEIGHT:Float = 130;

	var lastScale:Float = 1.0;
	var bitmaps:Array<BitmapData> = [];
	var lerpTime:Float = 0.0;
	var countedTime:Float = 0.0;
	var timePassed:Float = -1.0;
	public var intendedY:Float = 20.0;

	public function new(connected:Bool, isHeadphones:Bool, deviceName:String)
	{
		super();

		var accentColor:Int = connected ? 0xFF38F28D : 0xFFFF4D5A;

		// Rounded black card matching AchievementPopup (420x130, radius 16) + subtle status border
		graphics.lineStyle(2, accentColor, 0.85);
		graphics.beginFill(FlxColor.BLACK, 0.92);
		graphics.drawRoundRect(0, 0, CARD_WIDTH, CARD_HEIGHT, 16, 16);
		graphics.endFill();
		graphics.lineStyle();

		// Icon bitmap (96x96 at 17, 17)
		var iconBmp:BitmapData = buildDeviceIconBitmap(96, connected, isHeadphones, accentColor);
		bitmaps.push(iconBmp);
		graphics.beginBitmapFill(iconBmp, new Matrix(1, 0, 0, 1, 17, 17), false, ClientPrefs.data.antialiasing);
		graphics.drawRect(17, 17, 96, 96);
		graphics.endFill();

		// Localized header + device name
		var isSpanish:Bool = (ClientPrefs.data != null && ClientPrefs.data.language != null && ClientPrefs.data.language.toLowerCase().startsWith('es'));
		var titleStr:String;
		if (isHeadphones)
			titleStr = connected ? (isSpanish ? 'Audifonos Conectados' : 'Headphones Connected') : (isSpanish ? 'Audifonos Desconectados' : 'Headphones Disconnected');
		else
			titleStr = connected ? (isSpanish ? 'Control Conectado' : 'Controller Connected') : (isSpanish ? 'Control Desconectado' : 'Controller Disconnected');

		var cleanDevName:String = (deviceName != null && deviceName.trim().length > 0) ? deviceName.trim() : (isHeadphones ? 'Headphones' : 'Controller');

		var textX:Float = 128;
		var textY:Float = 28;

		var titleField:FlxText = new FlxText(0, 0, 276, '', 17);
		titleField.setFormat(Paths.font("vcr.ttf"), 17, accentColor, LEFT);
		drawTextAt(titleField, titleStr, textX, textY);
		titleField.graphic.bitmap.dispose();
		titleField.graphic.bitmap.disposeImage();
		titleField.destroy();

		var descField:FlxText = new FlxText(0, 0, 276, '', 16);
		descField.setFormat(Paths.font("vcr.ttf"), 16, FlxColor.WHITE, LEFT);
		drawTextAt(descField, cleanDevName, textX, textY + 32);
		graphics.endFill();
		descField.graphic.bitmap.dispose();
		descField.graphic.bitmap.disposeImage();
		descField.destroy();

		FlxG.stage.addEventListener(Event.RESIZE, onResize);
		addEventListener(Event.ENTER_FRAME, update);

		FlxG.game.addChild(this);

		updateLayoutScale(true);
	}

	function buildDeviceIconBitmap(size:Int, connected:Bool, isHeadphones:Bool, accentColor:Int):BitmapData
	{
		var shape:Shape = new Shape();

		// Soft inner icon badge
		shape.graphics.beginFill(0x161822, 1.0);
		shape.graphics.lineStyle(2, accentColor, 0.55);
		shape.graphics.drawRoundRect(2, 2, size - 4, size - 4, 14, 14);
		shape.graphics.endFill();

		if (isHeadphones)
		{
			// Headband arc
			shape.graphics.lineStyle(6, 0xFFFFFF, 1.0);
			shape.graphics.drawCircle(48, 48, 22);
			// Mask lower half of circle so only top headband remains
			shape.graphics.lineStyle();
			shape.graphics.beginFill(0x161822, 1.0);
			shape.graphics.drawRect(18, 48, 60, 32);
			shape.graphics.endFill();

			// Left & Right earcups
			shape.graphics.beginFill(accentColor, 1.0);
			shape.graphics.drawRoundRect(20, 44, 13, 24, 6, 6);
			shape.graphics.drawRoundRect(63, 44, 13, 24, 6, 6);
			shape.graphics.endFill();
		}
		else
		{
			// Gamepad body
			shape.graphics.beginFill(0xFFFFFF, 0.95);
			shape.graphics.drawRoundRect(16, 30, 64, 36, 16, 16);
			shape.graphics.drawCircle(25, 60, 10);
			shape.graphics.drawCircle(71, 60, 10);
			shape.graphics.endFill();

			// D-Pad on left
			shape.graphics.beginFill(0x161822, 1.0);
			shape.graphics.drawRect(26, 44, 14, 5);
			shape.graphics.drawRect(30.5, 39.5, 5, 14);
			shape.graphics.endFill();

			// Action buttons on right
			shape.graphics.beginFill(accentColor, 1.0);
			shape.graphics.drawCircle(62, 43, 3.5);
			shape.graphics.drawCircle(69, 49, 3.5);
			shape.graphics.endFill();
		}

		if (!connected)
		{
			// Diagonal disconnect slash
			shape.graphics.lineStyle(4, 0xFFFF4D5A, 0.95);
			shape.graphics.moveTo(22, 74);
			shape.graphics.lineTo(74, 22);
		}

		var bmp:BitmapData = new BitmapData(size, size, true, 0);
		bmp.draw(shape, null, null, null, null, true);
		return bmp;
	}

	function drawTextAt(text:FlxText, str:String, textX:Float, textY:Float):Void
	{
		text.text = str;
		text.updateHitbox();

		var clonedBitmap:BitmapData = text.graphic.bitmap.clone();
		bitmaps.push(clonedBitmap);
		graphics.beginBitmapFill(clonedBitmap, new Matrix(1, 0, 0, 1, textX, textY), false, ClientPrefs.data.antialiasing);
		graphics.drawRect(textX, textY, clonedBitmap.width, clonedBitmap.height);
		graphics.endFill();
	}

	function updateLayoutScale(initial:Bool = false):Void
	{
		var gameW:Float = (FlxG.scaleMode != null) ? FlxG.scaleMode.gameSize.x : FlxG.stage.stageWidth;
		var gameH:Float = (FlxG.scaleMode != null) ? FlxG.scaleMode.gameSize.y : FlxG.stage.stageHeight;
		var mult:Float = gameH / FlxG.height;
		if (mult <= 0)
			mult = 1.0;

		scaleX = mult;
		scaleY = mult;
		x = gameW - ((CARD_WIDTH + 20) * mult);
		if (initial)
			y = -CARD_HEIGHT * mult;
		else
			y = (mult / lastScale) * y;
		lastScale = mult;
	}

	function update(e:Event):Void
	{
		if (timePassed < 0)
		{
			timePassed = Lib.getTimer();
			return;
		}

		var time:Int = Lib.getTimer();
		var elapsed:Float = (time - timePassed) / 1000.0;
		timePassed = time;

		if (elapsed >= 0.5)
			return;

		countedTime += elapsed;
		if (countedTime < 3.2)
		{
			lerpTime = Math.min(1.0, lerpTime + elapsed);
			y = ((FlxEase.elasticOut(lerpTime) * (intendedY + CARD_HEIGHT)) - CARD_HEIGHT) * lastScale;
		}
		else
		{
			y -= FlxG.height * 2.0 * elapsed * lastScale;
			if (y <= -CARD_HEIGHT * lastScale)
				destroy();
		}
	}

	private function onResize(e:Event):Void
	{
		updateLayoutScale(false);
	}

	public function destroy():Void
	{
		DeviceNotifyManager.popups.remove(this);

		if (FlxG.game != null && FlxG.game.contains(this))
			FlxG.game.removeChild(this);

		if (FlxG.stage != null)
			FlxG.stage.removeEventListener(Event.RESIZE, onResize);

		removeEventListener(Event.ENTER_FRAME, update);

		if (bitmaps != null)
		{
			for (clonedBitmap in bitmaps)
			{
				if (clonedBitmap != null)
				{
					clonedBitmap.dispose();
					clonedBitmap.disposeImage();
				}
			}
			bitmaps = null;
		}
	}
}
