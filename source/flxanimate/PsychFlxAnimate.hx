package flxanimate;

import flixel.util.FlxDestroyUtil;
import flixel.system.FlxAssets.FlxGraphicAsset;
import flxanimate.frames.FlxAnimateFrames;
import flxanimate.data.AnimationData;
import flxanimate.FlxAnimate as OriginalFlxAnimate;

class PsychFlxAnimate extends OriginalFlxAnimate
{
	public function loadAtlasEx(img:FlxGraphicAsset, pathOrStr:String = null, myJson:Dynamic = null)
	{
		var animJson:AnimAtlas = null;
		if(myJson != null && (myJson is String))
		{
			var trimmedJson:String = cast(myJson, String).trim();
			if(trimmedJson.length >= 5 && trimmedJson.substr(trimmedJson.length - 5).toLowerCase() == '.json')
				myJson = Paths.getCachedText(myJson); //is a path
			if(myJson != null)
				animJson = cast haxe.Json.parse(_removeBOM(myJson));
		}
		else if(myJson != null) animJson = cast myJson;

		if(pathOrStr == null) return;

		var isXml:Null<Bool> = null;
		var myData:Dynamic = pathOrStr;

		var trimmed:String = pathOrStr.trim();
		trimmed = trimmed.length >= 5 ? trimmed.substr(trimmed.length - 5).toLowerCase() : trimmed.toLowerCase();

		if(trimmed == '.json') //Path is json
		{
			myData = Paths.getCachedText(pathOrStr);
			isXml = false;
		}
		else if (trimmed.length >= 4 && trimmed.substr(trimmed.length - 4) == '.xml') //Path is xml
		{
			myData = Paths.getCachedText(pathOrStr);
			isXml = true;
		}
		if(myData == null) return;
		myData = _removeBOM(myData);

		// Automatic if everything else fails
		switch(isXml)
		{
			case true:
				myData = Xml.parse(myData);
			case false:
				myData = haxe.Json.parse(myData);
			case null:
				try
				{
					myData = haxe.Json.parse(myData);
					isXml = false;
					//trace('JSON parsed successfully!');
				}
				catch(e)
				{
					myData = Xml.parse(myData);
					isXml = true;
					//trace('XML parsed successfully!');
				}
		}

		if(anim != null && animJson != null) anim._loadAtlas(animJson);
		if(!isXml) frames = FlxAnimateFrames.fromSpriteMap(cast myData, img);
		else frames = FlxAnimateFrames.fromSparrow(cast myData, img);
		if(anim != null && anim.curInstance != null && anim.curInstance.symbol != null)
			origin = anim.curInstance.symbol.transformationPoint;
	}

	override function draw()
	{
		if(anim.curInstance == null || anim.curSymbol == null) return;
		super.draw();
	}

	override function destroy()
	{
		try
		{
			super.destroy();
		}
		catch(e:haxe.Exception)
		{
			if(anim != null)
			{
				anim.curInstance = FlxDestroyUtil.destroy(anim.curInstance);
				anim.stageInstance = FlxDestroyUtil.destroy(anim.stageInstance);
				//anim.metadata = FlxDestroyUtil.destroy(anim.metadata);
				if(anim.metadata != null) anim.metadata.destroy();
				anim.symbolDictionary = null;
			}
		}
	}

	function _removeBOM(str:String) //Removes BOM byte order indicator
	{
		if (str.charCodeAt(0) == 0xFEFF) str = str.substr(1); //myData = myData.substr(2);
		return str;
	}

	public function pauseAnimation()
	{
		if(anim.curInstance == null || anim.curSymbol == null) return;
		anim.pause();
	}
	public function resumeAnimation()
	{
		if(anim.curInstance == null || anim.curSymbol == null) return;
		anim.play();
	}
}