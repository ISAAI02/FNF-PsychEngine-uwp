package hxvlc.flixel;

#if (winrt && hxvlc && flixel)
import flixel.FlxG;
import flixel.util.FlxAxes;

class FlxVideo extends FlxInternalVideo
{
	public var resizeMode(default, set):FlxAxes = FlxAxes.XY;
	public var autoResize:Bool = true;

	public function new(?instance:Dynamic, smoothing:Bool = true):Void
	{
		super(instance, smoothing);

		onFormatSetup.add(function():Void
		{
			if (!FlxG.signals.gameResized.has(onGameResized))
				FlxG.signals.gameResized.add(onGameResized);

			onGameResized(FlxG.stage.stageWidth, FlxG.stage.stageHeight);
		});
	}

	public override function dispose():Void
	{
		if (FlxG.signals.gameResized.has(onGameResized))
			FlxG.signals.gameResized.remove(onGameResized);

		super.dispose();
	}

	@:noCompletion
	private function onGameResized(width:Int, height:Int):Void
	{
		if (autoResize && (resizeMode.x || resizeMode.y) && bitmapData != null)
		{
			this.width = resizeMode.x ? FlxG.scaleMode.gameSize.x : bitmapData.width;
			this.height = resizeMode.y ? FlxG.scaleMode.gameSize.y : bitmapData.height;
		}
	}

	@:noCompletion
	private function set_resizeMode(value:FlxAxes):FlxAxes
	{
		resizeMode = value;
		onGameResized(FlxG.stage.stageWidth, FlxG.stage.stageHeight);
		return resizeMode;
	}
}
#end
