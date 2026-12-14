package hxvlc.flixel;

#if (winrt && hxvlc && flixel)
import flixel.FlxG;
import flixel.FlxSprite;
import flixel.graphics.FlxGraphic;
import flixel.util.FlxColor;
import shaders.VideoSmoothMotionShader;

import openfl.display.BitmapData;

class FlxVideoSprite extends FlxSprite
{
	public var bitmap:Null<FlxInternalVideo>;
	public var autoVolumeHandle:Bool = true;
	@:noCompletion private var smoothShader:Null<VideoSmoothMotionShader> = null;
	@:noCompletion private static var smoothShaderFailed:Bool = false;

	public function new(?x:Float = 0, ?y:Float = 0):Void
	{
		super(x, y);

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

	public override function update(elapsed:Float):Void
	{
		updateSmoothMotionShader();
		super.update(elapsed);
	}

	@:noCompletion
	private function updateSmoothMotionShader():Void
	{
		final wantSmooth:Bool = (!smoothShaderFailed && bitmap != null && bitmap.bitmapData != null && backend.ClientPrefs.data != null && backend.ClientPrefs.data.videoSmoothMotion && backend.ClientPrefs.data.shaders);
		if (wantSmooth)
		{
			if (this.shader != null && this.shader != smoothShader)
				return;
			try
			{
				if (smoothShader == null)
					smoothShader = new VideoSmoothMotionShader();
				if (this.shader != smoothShader)
					this.shader = smoothShader;

				var blend:Float = 1.0;
				if (bitmap.hasPrevFrame && bitmap.prevBitmapData != null && bitmap.isPlaying && bitmap.frameIntervalSec > 0.001)
				{
					blend = (haxe.Timer.stamp() - bitmap.lastFrameStamp) / bitmap.frameIntervalSec;
					if (blend < 0.0) blend = 0.0;
					else if (blend > 1.0) blend = 1.0;
				}
				smoothShader.setFrameState(blend, bitmap.hasPrevFrame ? bitmap.prevBitmapData : bitmap.bitmapData, bitmap.bitmapData.width, bitmap.bitmapData.height);
			}
			catch (_:Dynamic)
			{
				smoothShaderFailed = true;
				if (this.shader == smoothShader)
					this.shader = null;
				smoothShader = null;
			}
		}
		else if (this.shader != null && this.shader == smoothShader)
		{
			this.shader = null;
		}
	}

	public override function destroy():Void
	{
		if (this.shader == smoothShader)
			this.shader = null;
		smoothShader = null;
		super.destroy();

		if (bitmap != null)
		{
			FlxG.removeChild(bitmap);
			bitmap.dispose();
			bitmap = null;
		}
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
