package hxvlc.flixel;

#if (winrt && hxvlc && flixel)
import flixel.FlxG;
import flixel.FlxSprite;
import flixel.graphics.FlxGraphic;
import flixel.util.FlxColor;

import openfl.display.BitmapData;

class FlxVideoSprite extends FlxSprite
{
	public var bitmap:Null<FlxInternalVideo>;
	public var autoVolumeHandle:Bool = true;
	@:noCompletion private static var _sharedEmptyGraphic:Null<FlxGraphic> = null;

	public function new(?x:Float = 0, ?y:Float = 0):Void
	{
		super(x, y);

		if (_sharedEmptyGraphic == null)
		{
			_sharedEmptyGraphic = FlxGraphic.fromBitmapData(new BitmapData(1, 1, true, 0x00000000), false, '__hxvlc_empty_transparent__', false);
			if (_sharedEmptyGraphic != null)
			{
				_sharedEmptyGraphic.persist = true;
				_sharedEmptyGraphic.destroyOnNoUse = false;
			}
		}
		if (_sharedEmptyGraphic != null)
			loadGraphic(_sharedEmptyGraphic);
		else
			makeGraphic(1, 1, FlxColor.TRANSPARENT);

		bitmap = new FlxInternalVideo(null, antialiasing);
		bitmap.onFormatSetup.add(function():Void
		{
			final videoBitmapData:Null<BitmapData> = bitmap != null ? bitmap.bitmapData : null;
			if (videoBitmapData != null)
				loadGraphic(FlxGraphic.fromBitmapData(videoBitmapData, false, null, false));
		});
		bitmap.visible = false;
		FlxG.game.addChild(bitmap);
	}

	public function load(location:hxvlc.openfl.Location, ?options:Array<String>):Bool
	{
		return bitmap != null ? bitmap.load(location, options) : false;
	}

	public function precache(location:hxvlc.openfl.Location, ?options:Array<String>):Bool
	{
		return bitmap != null ? bitmap.precache(location, options) : false;
	}

	public function loadFromSubItem(index:Int, ?options:Array<String>):Bool
	{
		return bitmap != null ? bitmap.loadFromSubItem(index, options) : false;
	}

	public function parseWithOptions(parse_flag:Int, timeout:Int):Bool
	{
		return bitmap != null ? bitmap.parseWithOptions(parse_flag, timeout) : false;
	}

	public function parseStop():Void
	{
		if (bitmap != null)
			bitmap.parseStop();
	}

	public function addSlave(type:Int, location:String, select:Bool):Bool
	{
		return bitmap != null ? bitmap.addSlave(type, location, select) : false;
	}

	public function play():Bool
	{
		return bitmap != null ? bitmap.play() : false;
	}

	public function stop():Void
	{
		if (bitmap != null)
			bitmap.stop();
	}

	public function pause():Void
	{
		if (bitmap != null)
			bitmap.pause();
	}

	public function resume():Void
	{
		if (bitmap != null)
			bitmap.resume();
	}

	public function togglePaused():Void
	{
		if (bitmap != null)
			bitmap.togglePaused();
	}

	public override function draw():Void
	{
		if (bitmap == null || !bitmap.hasVideoFrame)
			return;
		super.draw();
	}

	public override function destroy():Void
	{
		if (bitmap != null)
		{
			FlxG.removeChild(bitmap);
			bitmap.dispose();
			bitmap = null;
		}
		super.destroy();
	}

	public override function kill():Void
	{
		if (bitmap != null)
			bitmap.pause();

		super.kill();
	}

	public override function revive():Void
	{
		super.revive();

		if (bitmap != null)
			bitmap.resume();
	}

	@:noCompletion
	private override function set_antialiasing(value:Bool):Bool
	{
		return antialiasing = (bitmap == null ? value : (bitmap.smoothing = value));
	}
}
#end
