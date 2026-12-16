package flxanimate;

import flixel.util.FlxDestroyUtil;
import flixel.system.FlxAssets.FlxGraphicAsset;
import flxanimate.frames.FlxAnimateFrames;
import flxanimate.data.AnimationData;
import flxanimate.FlxAnimate as OriginalFlxAnimate;

@:access(flxanimate.FlxAnimate)
@:access(openfl.geom.Rectangle)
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
			{
				try
				{
					animJson = cast haxe.Json.parse(_removeBOM(myJson));
				}
				catch (e:Dynamic)
				{
					return;
				}
			}
		}
		else if(myJson != null) animJson = cast myJson;

		if(img == null || pathOrStr == null) return;

		var isXml:Null<Bool> = null;
		var myData:Dynamic = pathOrStr;

		var trimmed:String = pathOrStr.trim();
		trimmed = trimmed.length >= 5 ? trimmed.substr(trimmed.length - 5).toLowerCase() : trimmed.toLowerCase();

		try
		{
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
		}
		catch (e:Dynamic)
		{
			return;
		}
		if(myData == null) return;

		if(anim != null && animJson != null)
		{
			anim._loadAtlas(animJson);
			#if winrt
			if (anim.metadata != null)
				anim.metadata.skipFilters = true;
			#end
		}
		if(!isXml) frames = FlxAnimateFrames.fromSpriteMap(cast myData, img);
		else frames = FlxAnimateFrames.fromSparrow(cast myData, img);
		if(anim != null && anim.curInstance != null && anim.curInstance.symbol != null)
			origin = anim.curInstance.symbol.transformationPoint;
	}

	public override function updateAnimation(elapsed:Float)
	{
		if(anim == null || anim.curInstance == null || anim.curSymbol == null) return;
		if(anim.framerate <= 0 || Math.isNaN(anim.framerate)) return;
		super.updateAnimation(elapsed);
	}

	override function draw()
	{
		if(anim == null || frames == null || anim.curInstance == null || anim.curSymbol == null || anim.metadata == null || anim.symbolDictionary == null) return;
		super.draw();
	}

	override function limbOnScreen(limb:flixel.graphics.frames.FlxFrame, m:flixel.math.FlxMatrix, ?Camera:flixel.FlxCamera = null):Bool
	{
		if (Camera == null)
			Camera = flixel.FlxG.camera;
		if (limb == null || limb.frame == null || rect == null)
			return false;

		limb.frame.copyToFlash(rect);
		rect.offset(-rect.x, -rect.y);
		rect.__transform(rect, m);
		_point.copyFromFlash(rect.topLeft);

		if (_indicator != limb && _pivot != limb)
			_flashRect = _flashRect.union(rect);

		if (Camera == null)
			return true;

		var marginX:Float = Math.max(256.0, Camera.width * 0.5);
		var marginY:Float = Math.max(256.0, Camera.height * 0.5);
		return (_point.x + rect.width >= Camera.viewMarginLeft - marginX)
			&& (_point.x <= Camera.viewMarginRight + marginX)
			&& (_point.y + rect.height >= Camera.viewMarginTop - marginY)
			&& (_point.y <= Camera.viewMarginBottom + marginY);
	}

	override function destroy()
	{
		if(anim != null)
		{
			anim.pause();
			anim.curInstance = FlxDestroyUtil.destroy(anim.curInstance);
			anim.stageInstance = FlxDestroyUtil.destroy(anim.stageInstance);
			if(anim.metadata != null)
			{
				anim.metadata.destroy();
				anim.metadata = null;
			}
			if(anim.symbolDictionary != null)
			{
				for (symbol in anim.symbolDictionary.iterator())
				{
					if (symbol != null)
						symbol.destroy();
				}
				anim.symbolDictionary = null;
			}
			anim = null;
		}
		try
		{
			if(rect != null)
			{
				openfl.geom.Rectangle.__pool.release(rect);
				rect = null;
			}
		}
		catch (e:Dynamic) {}
		super.destroy();
	}

	function _removeBOM(str:String) //Removes BOM byte order indicator
	{
		if (str.charCodeAt(0) == 0xFEFF) str = str.substr(1); //myData = myData.substr(2);
		return str;
	}

	public function pauseAnimation()
	{
		if(anim == null || anim.curInstance == null || anim.curSymbol == null) return;
		anim.pause();
	}
	public function resumeAnimation()
	{
		if(anim == null || anim.curInstance == null || anim.curSymbol == null) return;
		anim.play();
	}
}