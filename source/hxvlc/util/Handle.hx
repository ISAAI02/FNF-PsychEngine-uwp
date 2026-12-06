package hxvlc.util;

#if winrt
import hxvlc.uwp.UWPVideoBackend;

class Handle
{
	public static var sharedInstance:Dynamic = null;
	public static var loading(default, null):Bool = false;

	public static function init(?options:Array<String>):Bool
	{
		UWPVideoBackend.warmupAsync();
		return true;
	}

	public static function initAsync(?options:Array<String>, ?finishCallback:Bool->Void):Void
	{
		UWPVideoBackend.warmupAsync();
		if (finishCallback != null)
			finishCallback(true);
	}

	public static function dispose():Void
	{
		sharedInstance = null;
	}
}
#end
