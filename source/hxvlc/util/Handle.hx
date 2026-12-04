package hxvlc.util;

#if winrt
class Handle
{
	public static var sharedInstance:Dynamic = null;
	public static var loading(default, null):Bool = false;

	public static function init(?options:Array<String>):Bool
	{
		return true;
	}

	public static function initAsync(?options:Array<String>, ?finishCallback:Bool->Void):Void
	{
		if (finishCallback != null)
			finishCallback(true);
	}

	public static function dispose():Void
	{
		sharedInstance = null;
	}
}
#end
