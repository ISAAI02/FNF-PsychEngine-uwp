package backend;

import flixel.graphics.frames.FlxFrame.FlxFrameAngle;
import flixel.graphics.frames.FlxAtlasFrames;
import flixel.graphics.FlxGraphic;
import flixel.math.FlxRect;
import flixel.system.FlxAssets;

import openfl.display.BitmapData;
import openfl.display3D.textures.RectangleTexture;
import openfl.utils.AssetType;
import openfl.utils.Assets as OpenFlAssets;
#if sys
import openfl.text.Font as OpenFlFont;
import openfl.utils.ByteArray;
#end
import openfl.system.System;
import openfl.geom.Rectangle;

import lime.utils.Assets;
import flash.media.Sound;

import haxe.Json;

#if (sys && target.threaded)
import sys.thread.Mutex;
#end

#if MODS_ALLOWED
import backend.Mods;
#end

@:access(openfl.display.BitmapData)
class Paths
{
	inline public static var SOUND_EXT = #if web "mp3" #else "ogg" #end;
	inline public static var VIDEO_EXT = "mp4";

	public static function excludeAsset(key:String) {
		if (!dumpExclusions.contains(key))
			dumpExclusions.push(key);
	}

	public static var dumpExclusions:Array<String> = [
		'assets/shared/music/freakyMenu.$SOUND_EXT',
		'assets/shared/music/breakfast.$SOUND_EXT',
		'assets/shared/sounds/scrollMenu.$SOUND_EXT',
		'assets/shared/sounds/confirmMenu.$SOUND_EXT',
		'assets/shared/sounds/cancelMenu.$SOUND_EXT',
		'images/alphabet.png',
		'images/menuBG.png',
		'images/menuDesat.png',
		'images/menuBGMagenta.png',
		'images/mainmenu/menu_story_mode.png',
		'images/mainmenu/menu_freeplay.png',
		'images/mainmenu/menu_mods.png',
		'images/mainmenu/menu_credits.png',
		'images/mainmenu/menu_achievements.png',
		'images/mainmenu/menu_options.png'
	];
	// haya I love you for the base cache dump I took to the max
	public static function clearUnusedMemory(majorGc:Bool = false)
	{
		var disposedCount:Int = 0;
		// clear non local assets in the tracked assets list
		for (key in currentTrackedAssets.keys())
		{
			// if it is not currently contained within the used local assets
			if (!localTrackedAssets.contains(key) && !dumpExclusions.contains(key))
			{
				destroyGraphic(currentTrackedAssets.get(key)); // get rid of the graphic
				currentTrackedAssets.remove(key); // and remove the key from local cache map
				disposedCount++;
			}
		}

		if (disposedCount > 0)
		{
			#if cpp
			cpp.NativeGc.run(majorGc);
			#else
			System.gc();
			#end
		}
	}

	public static function prewarmTrackedTexturesOnGPU():Void
	{
		if (FlxG.stage == null || FlxG.stage.context3D == null)
			return;
		var ctx = FlxG.stage.context3D;
		for (key in localTrackedAssets)
		{
			var graph:FlxGraphic = currentTrackedAssets.get(key);
			if (graph != null && graph.bitmap != null && graph.bitmap.__texture == null && graph.bitmap.image != null)
			{
				try
				{
					graph.bitmap.getTexture(ctx);
				}
				catch (e:Dynamic) {}
			}
		}
	}

	// define the locally tracked assets
	public static var localTrackedAssets:Array<String> = [];

	@:access(flixel.system.frontEnds.BitmapFrontEnd._cache)
	public static function clearStoredMemory()
	{
		// clear anything not in the tracked assets list
		for (key in FlxG.bitmap._cache.keys())
		{
			if (!currentTrackedAssets.exists(key))
				destroyGraphic(FlxG.bitmap.get(key));
		}

		// clear all sounds that are cached
		for (key => asset in currentTrackedSounds)
		{
			if (!localTrackedAssets.contains(key) && !dumpExclusions.contains(key) && asset != null)
			{
				Assets.cache.clear(key);
				currentTrackedSounds.remove(key);
			}
		}
		// flags everything to be cleared out next unused memory clear
		localTrackedAssets = [];
		#if !html5 openfl.Assets.cache.clear("songs"); #end
	}

	public static function freeGraphicsFromMemory()
	{
		var protectedGfx:Array<FlxGraphic> = [];
		function checkForGraphics(spr:Dynamic)
		{
			try
			{
				var grp:Array<Dynamic> = Reflect.getProperty(spr, 'members');
				if(grp != null)
				{
					//trace('is actually a group');
					for (member in grp)
					{
						checkForGraphics(member);
					}
					return;
				}
			}

			//trace('check...');
			try
			{
				var gfx:FlxGraphic = Reflect.getProperty(spr, 'graphic');
				if(gfx != null)
				{
					protectedGfx.push(gfx);
					//trace('gfx added to the list successfully!');
				}
			}
			catch(e:Dynamic) {}

			try
			{
				var atlasObj:Dynamic = Reflect.getProperty(spr, 'atlas');
				if(atlasObj != null)
				{
					var atlasGfx:FlxGraphic = Reflect.getProperty(atlasObj, 'graphic');
					if(atlasGfx != null)
						protectedGfx.push(atlasGfx);
				}
			}
			catch(e:Dynamic) {}
		}

		for (member in FlxG.state.members)
			checkForGraphics(member);

		if(FlxG.state.subState != null)
			for (member in FlxG.state.subState.members)
				checkForGraphics(member);

		for (key in currentTrackedAssets.keys())
		{
			// if it is not currently contained within the used local assets
			if (!dumpExclusions.contains(key))
			{
				var graphic:FlxGraphic = currentTrackedAssets.get(key);
				if(!protectedGfx.contains(graphic))
				{
					destroyGraphic(graphic); // get rid of the graphic
					currentTrackedAssets.remove(key); // and remove the key from local cache map
					//trace('deleted $key');
				}
			}
		}
	}

	inline static function destroyGraphic(graphic:FlxGraphic)
	{
		// free some gpu memory
		if (graphic != null && graphic.bitmap != null && graphic.bitmap.__texture != null)
			graphic.bitmap.__texture.dispose();
		FlxG.bitmap.remove(graphic);
	}

	static public var currentLevel:String;
	static public function setCurrentLevel(name:String)
		currentLevel = name.toLowerCase();

	public static function getPath(file:String, ?type:AssetType = TEXT, ?parentfolder:String, ?modsAllowed:Bool = true):String
	{
		#if MODS_ALLOWED
		if(modsAllowed)
		{
			var customFile:String = file;
			if (parentfolder != null) customFile = '$parentfolder/$file';

			var modded:String = modFolders(customFile);
			if(fastExists(modded)) return modded;
		}
		#end
		if(parentfolder == "mobile")
			return getSharedPath('mobile/$file');

		if (parentfolder != null)
			return getFolderPath(file, parentfolder);

		if (currentLevel != null && currentLevel != 'shared')
		{
			var levelPath = getFolderPath(file, currentLevel);
			if (OpenFlAssets.exists(levelPath, type))
				return levelPath;
		}
		return getSharedPath(file);
	}

	inline static public function getFolderPath(file:String, folder = "shared")
		return 'assets/$folder/$file';

	inline public static function getSharedPath(file:String = '')
		return 'assets/shared/$file';

	inline static public function txt(key:String, ?folder:String)
		return getPath('data/$key.txt', TEXT, folder, true);

	inline static public function xml(key:String, ?folder:String)
		return getPath('data/$key.xml', TEXT, folder, true);

	inline static public function json(key:String, ?folder:String)
		return getPath('data/$key.json', TEXT, folder, true);

	inline static public function shaderFragment(key:String, ?folder:String)
		return getPath('shaders/$key.frag', TEXT, folder, true);

	inline static public function shaderVertex(key:String, ?folder:String)
		return getPath('shaders/$key.vert', TEXT, folder, true);

	inline static public function lua(key:String, ?folder:String)
		return getPath('$key.lua', TEXT, folder, true);

	static public function video(key:String)
	{
		#if MODS_ALLOWED
		var file:String = modsVideo(key);
		if(fastExists(file)) return file;
		#end
		return 'assets/videos/$key.$VIDEO_EXT';
	}

	inline static public function sound(key:String, ?modsAllowed:Bool = true):Sound
		return returnSound('sounds/$key', modsAllowed);

	inline static public function music(key:String, ?modsAllowed:Bool = true):Sound
		return returnSound('music/$key', modsAllowed);

	inline static public function inst(song:String, ?modsAllowed:Bool = true):Sound
		return returnSound('${formatToSongPath(song)}/Inst', 'songs', modsAllowed);

	inline static public function voices(song:String, postfix:String = null, ?modsAllowed:Bool = true):Sound
	{
		var songKey:String = '${formatToSongPath(song)}/Voices';
		if(postfix != null) songKey += '-' + postfix;
		//trace('songKey test: $songKey');
		return returnSound(songKey, 'songs', modsAllowed, false);
	}

	inline static public function soundRandom(key:String, min:Int, max:Int, ?modsAllowed:Bool = true)
		return sound(key + FlxG.random.int(min, max), modsAllowed);

	public static var currentTrackedAssets:Map<String, FlxGraphic> = [];
	static public function image(key:String, ?parentFolder:String = null, ?allowGPU:Bool = true):FlxGraphic
	{
		key = Language.getFileTranslation('images/$key') + '.png';
		var bitmap:BitmapData = null;
		if (currentTrackedAssets.exists(key))
		{
			localTrackedAssets.push(key);
			return currentTrackedAssets.get(key);
		}
		return cacheBitmap(key, parentFolder, bitmap, allowGPU);
	}

	public static function cacheBitmap(key:String, ?parentFolder:String = null, ?bitmap:BitmapData, ?allowGPU:Bool = true):FlxGraphic
	{
		if (bitmap == null)
		{
			var file:String = getPath(key, IMAGE, parentFolder, true);
			#if MODS_ALLOWED
			if (fastModOrDiskExists(file))
				bitmap = BitmapData.fromFile(file);
			else #end if (OpenFlAssets.exists(file, IMAGE))
				bitmap = OpenFlAssets.getBitmapData(file);

			if (bitmap == null)
			{
				trace('Bitmap not found: $file | key: $key');
				return null;
			}
		}

		if (allowGPU && ClientPrefs.data.cacheOnGPU && bitmap.image != null)
		{
			bitmap.lock();
			if (bitmap.__texture == null)
			{
				bitmap.image.premultiplied = true;
				bitmap.getTexture(FlxG.stage.context3D);
			}
			bitmap.getSurface();
			bitmap.disposeImage();
			bitmap.image.data = null;
			bitmap.image = null;
			bitmap.readable = true;
		}

		var graph:FlxGraphic = FlxGraphic.fromBitmapData(bitmap, false, key);
		graph.persist = true;
		graph.destroyOnNoUse = false;

		currentTrackedAssets.set(key, graph);
		localTrackedAssets.push(key);
		return graph;
	}

	inline static public function getTextFromFile(key:String, ?ignoreMods:Bool = false):String
	{
		var path:String = getPath(key, TEXT, null, !ignoreMods);
		#if sys
		if (fastModOrDiskExists(path))
			return getCachedText(path);
		#end
		return (OpenFlAssets.exists(path, TEXT)) ? Assets.getText(path) : null;
	}

	private static function registerDiskFont(file:String):String
	{
		#if sys
		if (file == null || file.length == 0)
			return null;
		var lower:String = haxe.io.Path.removeTrailingSlashes(file.replace('\\', '/')).toLowerCase();
		#if (sys && target.threaded) _cacheMutex.acquire(); #end
		if (_loadedDiskFonts.exists(lower))
		{
			var existing:String = _loadedDiskFonts.get(lower);
			#if (sys && target.threaded) _cacheMutex.release(); #end
			return (existing != null && existing.length > 0) ? existing : null;
		}
		#if (sys && target.threaded) _cacheMutex.release(); #end

		var resolvedName:String = null;
		try
		{
			var bytes:haxe.io.Bytes = File.getBytes(file);
			if (bytes != null && bytes.length > 0)
			{
				var fontObj:OpenFlFont = OpenFlFont.fromBytes(ByteArray.fromBytes(bytes));
				if (fontObj != null && fontObj.fontName != null && fontObj.fontName.length > 0)
				{
					OpenFlFont.registerFont(fontObj);
					resolvedName = fontObj.fontName;
				}
			}
		}
		catch (e:Dynamic) {}

		#if (sys && target.threaded) _cacheMutex.acquire(); #end
		_loadedDiskFonts.set(lower, (resolvedName != null) ? resolvedName : '');
		#if (sys && target.threaded) _cacheMutex.release(); #end
		return resolvedName;
		#else
		return null;
		#end
	}

	static public function font(key:String):String
	{
		var folderKey:String = Language.getFileTranslation('fonts/$key');
		#if (MODS_ALLOWED && sys)
		var file:String = modFolders(folderKey);
		if(fastExists(file))
		{
			var registered:String = registerDiskFont(file);
			if (registered != null)
				return registered;
		}
		#end
		var assetFont:String = 'assets/$folderKey';
		return OpenFlAssets.exists(assetFont, FONT) ? assetFont : 'assets/fonts/$key';
	}

	public static function fileExists(key:String, type:AssetType, ?ignoreMods:Bool = false, ?parentFolder:String = null)
	{
		#if MODS_ALLOWED
		if(!ignoreMods)
		{
			var modKey:String = key;
			if(parentFolder == 'songs') modKey = 'songs/$key';

			for(mod in Mods.getGlobalMods())
				if (fastExists(mods('$mod/$modKey')))
					return true;
				#if linux
				else if (findFile('$mod/$modKey') != null)
					return true;
				#end

			if (fastExists(mods(Mods.currentModDirectory + '/' + modKey)) || fastExists(mods(modKey)))
				return true;
			#if linux
			else if (findFile(modKey) != null)
				return true;
			#end
		}
		#end
		var defaultPath:String = getPath(key, type, parentFolder, false);
		return (#if (sys && !winrt) FileSystem.exists(defaultPath) || #end OpenFlAssets.exists(defaultPath));
	}

	static public function getAtlas(key:String, ?parentFolder:String = null, ?allowGPU:Bool = true):FlxAtlasFrames
	{
		var useMod = false;
		var imageLoaded:FlxGraphic = image(key, parentFolder, allowGPU);

		var myXml:Dynamic = getPath('images/$key.xml', TEXT, parentFolder, true);
		if(OpenFlAssets.exists(myXml) #if MODS_ALLOWED || (fastModOrDiskExists(myXml) && (useMod = true)) #end )
		{
			#if MODS_ALLOWED
			return FlxAtlasFrames.fromSparrow(imageLoaded, (useMod ? getCachedText(myXml) : myXml));
			#else
			return FlxAtlasFrames.fromSparrow(imageLoaded, myXml);
			#end
		}
		else
		{
			var myJson:Dynamic = getPath('images/$key.json', TEXT, parentFolder, true);
			if(OpenFlAssets.exists(myJson) #if MODS_ALLOWED || (fastModOrDiskExists(myJson) && (useMod = true)) #end )
			{
				#if MODS_ALLOWED
				return FlxAtlasFrames.fromTexturePackerJson(imageLoaded, (useMod ? getCachedText(myJson) : myJson));
				#else
				return FlxAtlasFrames.fromTexturePackerJson(imageLoaded, myJson);
				#end
			}
		}
		return getPackerAtlas(key, parentFolder);
	}
	
	static public function getMultiAtlas(keys:Array<String>, ?parentFolder:String = null, ?allowGPU:Bool = true):FlxAtlasFrames
	{
		
		var parentFrames:FlxAtlasFrames = Paths.getAtlas(keys[0].trim());
		if(keys.length > 1)
		{
			var original:FlxAtlasFrames = parentFrames;
			parentFrames = new FlxAtlasFrames(parentFrames.parent);
			parentFrames.addAtlas(original, true);
			for (i in 1...keys.length)
			{
				var extraFrames:FlxAtlasFrames = Paths.getAtlas(keys[i].trim(), parentFolder, allowGPU);
				if(extraFrames != null)
					parentFrames.addAtlas(extraFrames, true);
			}
		}
		return parentFrames;
	}

	inline static public function getSparrowAtlas(key:String, ?parentFolder:String = null, ?allowGPU:Bool = true):FlxAtlasFrames
	{
		if(key.contains('psychic')) trace(key, parentFolder, allowGPU);
		var imageLoaded:FlxGraphic = image(key, parentFolder, allowGPU);
		#if MODS_ALLOWED
		var xml:String = modsXml(key);
		if(fastExists(xml))
			return FlxAtlasFrames.fromSparrow(imageLoaded, getCachedText(xml));

		var fallbackXml:String = getPath(Language.getFileTranslation('images/$key') + '.xml', TEXT, parentFolder);
		return FlxAtlasFrames.fromSparrow(imageLoaded, fastModOrDiskExists(fallbackXml) ? getCachedText(fallbackXml) : fallbackXml);
		#else
		return FlxAtlasFrames.fromSparrow(imageLoaded, getPath(Language.getFileTranslation('images/$key') + '.xml', TEXT, parentFolder));
		#end
	}

	inline static public function getPackerAtlas(key:String, ?parentFolder:String = null, ?allowGPU:Bool = true):FlxAtlasFrames
	{
		var imageLoaded:FlxGraphic = image(key, parentFolder, allowGPU);
		#if MODS_ALLOWED
		var txt:String = modsTxt(key);
		if(fastExists(txt))
			return FlxAtlasFrames.fromSpriteSheetPacker(imageLoaded, getCachedText(txt));

		var fallbackTxt:String = getPath(Language.getFileTranslation('images/$key') + '.txt', TEXT, parentFolder);
		return FlxAtlasFrames.fromSpriteSheetPacker(imageLoaded, fastModOrDiskExists(fallbackTxt) ? getCachedText(fallbackTxt) : fallbackTxt);
		#else
		return FlxAtlasFrames.fromSpriteSheetPacker(imageLoaded, getPath(Language.getFileTranslation('images/$key') + '.txt', TEXT, parentFolder));
		#end
	}

	inline static public function getAsepriteAtlas(key:String, ?parentFolder:String = null, ?allowGPU:Bool = true):FlxAtlasFrames
	{
		var imageLoaded:FlxGraphic = image(key, parentFolder, allowGPU);
		#if MODS_ALLOWED
		var json:String = modsImagesJson(key);
		if(fastExists(json))
			return FlxAtlasFrames.fromTexturePackerJson(imageLoaded, getCachedText(json));

		var fallbackJson:String = getPath(Language.getFileTranslation('images/$key') + '.json', TEXT, parentFolder);
		return FlxAtlasFrames.fromTexturePackerJson(imageLoaded, fastModOrDiskExists(fallbackJson) ? getCachedText(fallbackJson) : fallbackJson);
		#else
		return FlxAtlasFrames.fromTexturePackerJson(imageLoaded, getPath(Language.getFileTranslation('images/$key') + '.json', TEXT, parentFolder));
		#end
	}

	inline static public function formatToSongPath(path:String) {
		final invalidChars = ~/[~&;:<>#\s]/g;
		final hideChars = ~/[.,'"%?!]/g;

		return hideChars.replace(invalidChars.replace(path, '-'), '').trim().toLowerCase();
	}

	public static var currentTrackedSounds:Map<String, Sound> = [];
	public static function returnSound(key:String, ?path:String, ?modsAllowed:Bool = true, ?beepOnNull:Bool = true)
	{
		var file:String = getPath(Language.getFileTranslation(key) + '.$SOUND_EXT', SOUND, path, modsAllowed);

		//trace('precaching sound: $file');
		if(!currentTrackedSounds.exists(file))
		{
			#if sys
			if(fastModOrDiskExists(file))
				currentTrackedSounds.set(file, Sound.fromFile(file));
			else #end if(OpenFlAssets.exists(file, SOUND))
				currentTrackedSounds.set(file, OpenFlAssets.getSound(file));
			else if(beepOnNull)
			{
				trace('SOUND NOT FOUND: $key, PATH: $path');
				FlxG.log.error('SOUND NOT FOUND: $key, PATH: $path');
				return FlxAssets.getSound('flixel/sounds/beep');
			}
		}
		localTrackedAssets.push(file);
		if (key == 'music/freakyMenu' || key == 'music/breakfast' || key == 'sounds/scrollMenu' || key == 'sounds/confirmMenu' || key == 'sounds/cancelMenu')
			excludeAsset(file);
		return currentTrackedSounds.get(file);
	}

	#if MODS_ALLOWED
	inline static public function mods(key:String = '')
		return #if winrt StorageUtil.getExternalStorageDirectory() + #else Sys.getCwd() + #end 'mods/' + key;

	inline static public function modsJson(key:String)
		return modFolders('data/' + key + '.json');

	inline static public function modsVideo(key:String)
		return modFolders('videos/' + key + '.' + VIDEO_EXT);

	inline static public function modsSounds(path:String, key:String)
		return modFolders(path + '/' + key + '.' + SOUND_EXT);

	inline static public function modsImages(key:String)
		return modFolders('images/' + key + '.png');

	inline static public function modsXml(key:String)
		return modFolders('images/' + key + '.xml');

	inline static public function modsTxt(key:String)
		return modFolders('images/' + key + '.txt');

	inline static public function modsImagesJson(key:String)
		return modFolders('images/' + key + '.json');

	static public function modFolders(key:String)
	{
		if(Mods.currentModDirectory != null && Mods.currentModDirectory.length > 0)
		{
			var fileToCheck:String = mods(Mods.currentModDirectory + '/' + key);
			if(fastExists(fileToCheck))
				return fileToCheck;
			#if linux
			else
			{
				var newPath:String = findFile(key);
				if (newPath != null && FileSystem.exists(newPath))
					return newPath;
			}
			#end
		}

		for(mod in Mods.getGlobalMods())
		{
			var fileToCheck:String = mods(mod + '/' + key);
			if(fastExists(fileToCheck))
				return fileToCheck;
			#if linux
			else
			{
				var newPath:String = findFile(key);
				if (newPath != null && FileSystem.exists(newPath))
					return newPath;
			}
			#end
		}
		#if linux
		var fallbackModPath:String = findFile(key);
		if (fallbackModPath != null && FileSystem.exists(fallbackModPath))
			return fallbackModPath;
		#end
		return (#if winrt StorageUtil.getExternalStorageDirectory() + #else Sys.getCwd() + #end 'mods/' + key);
	}

	#if linux
	static function findFile(key:String):String {
		var targetParts:Array<String> = key.replace('\\', '/').split('/').filter(p -> p != '');
		if (targetParts.length == 0) return null;

		var searchDirs:Array<String> = [];
		if (Mods.currentModDirectory != null && Mods.currentModDirectory.length > 0)
			searchDirs.push(haxe.io.Path.removeTrailingSlashes(mods(Mods.currentModDirectory)));
		for (mod in Mods.getGlobalMods())
			searchDirs.push(haxe.io.Path.removeTrailingSlashes(mods(mod)));
		searchDirs.push(haxe.io.Path.removeTrailingSlashes(mods()));

		for (part in targetParts) {
			var nextDir:String = findNodeInDirs(searchDirs, part);
			if (nextDir == null) {
				return null;
			}

			searchDirs = [nextDir];
		}

		return FileSystem.exists(searchDirs[0]) ? searchDirs[0] : null;
	}

	static function findNodeInDirs(dirs:Array<String>, key:String):String {
		for (dir in dirs) {
			var node:String = findNode(dir, key);
			if (node != null) {
				return dir + '/' + node;
			}
		}
		return null;
	}

	static function findNode(dir:String, key:String):String {
		#if (sys && target.threaded) _cacheMutex.acquire(); #end
		var fileMap:Map<String, String> = _dirNodeCache.get(dir);
		if (fileMap == null)
		{
			fileMap = new Map();
			try {
				if (FileSystem.exists(dir) && FileSystem.isDirectory(dir))
				{
					for (file in FileSystem.readDirectory(dir)) {
						fileMap.set(file.toLowerCase(), file);
					}
				}
			} catch (e:Dynamic) {}
			_dirNodeCache.set(dir, fileMap);
		}
		var result:String = fileMap.get(key.toLowerCase());
		#if (sys && target.threaded) _cacheMutex.release(); #end
		return result;
	}
	#end
	#end

	#if (sys && target.threaded)
	private static var _cacheMutex:Mutex = new Mutex();
	#end
	private static var _dirNodeCache:Map<String, Map<String, String>> = new Map();
	private static var _assetsDirMap:Map<String, Array<String>> = null;
	private static var _modRamReady:Bool = false;
	private static var _modRootActual:String = '';
	private static var _modRootLower:String = '';
	private static var _modFilesLower:Map<String, Bool> = new Map();
	private static var _modKnownDirsLower:Map<String, Bool> = new Map();
	private static var _indexedModDirsLower:Map<String, Bool> = new Map();
	private static var _modDirsLower:Map<String, Array<String>> = new Map();
	private static var _modDirChildSeen:Map<String, Map<String, Bool>> = new Map();
	private static var _modTextCache:Map<String, String> = new Map();
	private static var _loadedDiskFonts:Map<String, String> = new Map();
	private static var _preindexedModRoots:Map<String, Bool> = new Map();

	private static function addModChildLeafLocked(parentLower:String, leaf:String):Void
	{
		var arr:Array<String> = _modDirsLower.get(parentLower);
		if (arr == null)
		{
			arr = [];
			_modDirsLower.set(parentLower, arr);
		}
		var seen:Map<String, Bool> = _modDirChildSeen.get(parentLower);
		if (seen == null)
		{
			seen = new Map();
			_modDirChildSeen.set(parentLower, seen);
		}
		var leafLower:String = leaf.toLowerCase();
		if (!seen.exists(leafLower))
		{
			seen.set(leafLower, true);
			arr.push(leaf);
		}
	}

	#if (winrt && MODS_ALLOWED)
	private static function indexSingleModDirFromAppLocked(dirActual:String, dirLower:String):Void
	{
		if (_indexedModDirsLower.exists(dirLower))
			return;
		#if (sys && target.threaded) _cacheMutex.release(); #end
		var raw:String = '';
		try {
			raw = StorageUtil.listDirEntriesFromApp(dirActual);
		} catch (e:Dynamic) {
			raw = '';
		}
		#if (sys && target.threaded) _cacheMutex.acquire(); #end
		if (_indexedModDirsLower.exists(dirLower))
			return;
		if (!_modDirsLower.exists(dirLower))
			_modDirsLower.set(dirLower, []);
		if (raw != null && raw.length > 0)
		{
			for (entryLine in raw.split('\n'))
			{
				if (entryLine == null || entryLine.length < 3) continue;
				var isDir:Bool = (entryLine.charCodeAt(0) == 'D'.code);
				var leaf:String = entryLine.substr(2);
				if (leaf.length == 0) continue;
				addModChildLeafLocked(dirLower, leaf);
				var childLower:String = dirLower + '/' + leaf.toLowerCase();
				if (isDir)
				{
					_modKnownDirsLower.set(childLower, true);
					if (!_modDirsLower.exists(childLower))
						_modDirsLower.set(childLower, []);
				}
				else
				{
					_modFilesLower.set(childLower, true);
				}
			}
		}
		_indexedModDirsLower.set(dirLower, true);
	}

	private static function ensureModPathIndexedLocked(norm:String, lower:String, includeSelfAsDir:Bool):Void
	{
		if (!StorageUtil.isDirectUsbMode() || _modRootLower.length == 0)
			return;
		if (lower == _modRootLower)
		{
			if (_modKnownDirsLower.exists(_modRootLower) && !_indexedModDirsLower.exists(_modRootLower))
				indexSingleModDirFromAppLocked(_modRootActual, _modRootLower);
			return;
		}
		if (!lower.startsWith(_modRootLower + '/'))
			return;

		if (!includeSelfAsDir)
		{
			if (_modFilesLower.exists(lower) || _modKnownDirsLower.exists(lower))
				return;
			var lastSlash:Int = lower.lastIndexOf('/');
			if (lastSlash > 0)
			{
				var immediateParent:String = lower.substr(0, lastSlash);
				if (_indexedModDirsLower.exists(immediateParent))
					return;
			}
		}
		else if (_indexedModDirsLower.exists(lower))
		{
			return;
		}

		if (!_indexedModDirsLower.exists(_modRootLower))
			indexSingleModDirFromAppLocked(_modRootActual, _modRootLower);

		var relNorm:String = norm.substr(_modRootLower.length + 1);
		var parts:Array<String> = relNorm.split('/');
		var limit:Int = includeSelfAsDir ? parts.length : (parts.length - 1);
		var curActual:String = _modRootActual;
		var curLower:String = _modRootLower;
		for (i in 0...limit)
		{
			var seg:String = parts[i];
			if (seg.length == 0) continue;
			curActual = curActual + '/' + seg;
			curLower = curLower + '/' + seg.toLowerCase();
			if (!_modKnownDirsLower.exists(curLower))
				return;
			if (!_indexedModDirsLower.exists(curLower))
				indexSingleModDirFromAppLocked(curActual, curLower);
		}
	}
	#end

	public static function resetModRamCache():Void
	{
		#if (sys && MODS_ALLOWED)
		#if (sys && target.threaded) _cacheMutex.acquire(); #end
		_modFilesLower.clear();
		_modKnownDirsLower.clear();
		_indexedModDirsLower.clear();
		_modDirsLower.clear();
		_modDirChildSeen.clear();
		_modTextCache.clear();
		_loadedDiskFonts.clear();
		_preindexedModRoots.clear();
		_modRootActual = '';
		_modRootLower = '';
		_modRamReady = false;
		#if (sys && target.threaded) _cacheMutex.release(); #end
		WeekData.clearCache();
		#end
	}

	public static function drainPendingModRamEntries():Void
	{
		#if (winrt && MODS_ALLOWED)
		var batch:String = StorageUtil.popPendingRamEntries();
		var peekedRoot:String = StorageUtil.peekResolvedXboxRoot();
		if ((batch == null || batch.length == 0) && (_modRootLower.length > 0 && !_modRootLower.startsWith('z:/xbox_usb_not_connected')))
			return;

		#if (sys && target.threaded) _cacheMutex.acquire(); #end
		if (peekedRoot != null && peekedRoot.length > 0 && !peekedRoot.toLowerCase().startsWith('z:/xbox_usb_not_connected'))
		{
			var candidateActual:String = haxe.io.Path.removeTrailingSlashes((peekedRoot + 'mods').replace('\\', '/'));
			if (candidateActual.length > 0)
			{
				_modRootActual = candidateActual;
				_modRootLower = candidateActual.toLowerCase();
			}
		}

		if (batch != null && batch.length > 0)
		{
			for (line in batch.split('\n'))
			{
				if (line == null || line.length < 3) continue;
				var kind:Int = line.charCodeAt(0);
				var clean:String = haxe.io.Path.removeTrailingSlashes(line.substr(2).replace('\\', '/'));
				if (clean.length == 0) continue;
				var lower:String = clean.toLowerCase();

				if (kind == 'I'.code)
				{
					_modKnownDirsLower.set(lower, true);
					_indexedModDirsLower.set(lower, true);
					if (!_modDirsLower.exists(lower))
						_modDirsLower.set(lower, []);
					continue;
				}

				var isDir:Bool = (kind == 'D'.code);
				if (isDir)
				{
					_modKnownDirsLower.set(lower, true);
					if (!_modDirsLower.exists(lower))
						_modDirsLower.set(lower, []);
				}
				else
				{
					_modFilesLower.set(lower, true);
				}

				var slashIdx:Int = clean.lastIndexOf('/');
				if (slashIdx > 0)
				{
					var parentClean:String = clean.substr(0, slashIdx);
					var parentLower:String = parentClean.toLowerCase();
					if (_modRootLower.length == 0 || parentLower == _modRootLower || parentLower.startsWith(_modRootLower + '/'))
					{
						var leaf:String = clean.substr(slashIdx + 1);
						if (leaf.length > 0)
							addModChildLeafLocked(parentLower, leaf);
					}
				}
			}
		}
		#if (sys && target.threaded) _cacheMutex.release(); #end
		#end
	}

	public static function finalizeModRamCache():Void
	{
		#if (winrt && MODS_ALLOWED)
		drainPendingModRamEntries();
		#if (sys && target.threaded) _cacheMutex.acquire(); #end
		var rootNorm:String = haxe.io.Path.removeTrailingSlashes(mods().replace('\\', '/'));
		_modRootActual = rootNorm;
		_modRootLower = rootNorm.toLowerCase();
		_modRamReady = true;
		#if (sys && target.threaded) _cacheMutex.release(); #end
		#end
	}

	public static function rebuildModRamCache(clearTextCache:Bool = false):Void
	{
		#if (sys && MODS_ALLOWED)
		#if winrt
		if (clearTextCache)
		{
			#if (sys && target.threaded) _cacheMutex.acquire(); #end
			_modTextCache.clear();
			#if (sys && target.threaded) _cacheMutex.release(); #end
		}
		finalizeModRamCache();
		return;
		#else
		#if (sys && target.threaded) _cacheMutex.acquire(); #end
		_modFilesLower.clear();
		_modDirsLower.clear();
		if (clearTextCache)
			_modTextCache.clear();
		_modRamReady = false;

		var rootNorm:String = haxe.io.Path.removeTrailingSlashes(mods().replace('\\', '/'));
		_modRootLower = rootNorm.toLowerCase();

		try
		{
			if (FileSystem.exists(rootNorm) && FileSystem.isDirectory(rootNorm))
			{
				function indexDir(dirPath:String, depth:Int):Void
				{
					if (depth > 20) return;
					var dirKey:String = dirPath.toLowerCase();
					var entries:Array<String> = [];
					try
					{
						entries = FileSystem.readDirectory(dirPath);
					}
					catch (e:Dynamic) { entries = []; }
					_modDirsLower.set(dirKey, entries);

					for (entry in entries)
					{
						var childPath:String = dirPath + '/' + entry;
						var isDir:Bool = false;
						try { isDir = FileSystem.isDirectory(childPath); } catch (e:Dynamic) {}
						if (isDir)
							indexDir(childPath, depth + 1);
						else
							_modFilesLower.set(childPath.toLowerCase(), true);
					}
				}
				indexDir(rootNorm, 0);
			}
		}
		catch (e:Dynamic) {}

		_modRamReady = true;
		#if (sys && target.threaded) _cacheMutex.release(); #end
		#end
		#end
	}

	public static function fastExists(path:String):Bool
	{
		if (path == null || path.length == 0)
			return false;
		#if sys
		#if winrt
		var norm:String = haxe.io.Path.removeTrailingSlashes(path.replace('\\', '/'));
		if (norm.startsWith('Z:/xbox_usb_not_connected'))
			return false;
		if (norm.startsWith('assets/'))
			return OpenFlAssets.exists(norm);
		if (_modRamReady)
		{
			var lower:String = norm.toLowerCase();
			if (lower == _modRootLower || lower.startsWith(_modRootLower + '/'))
			{
				#if (sys && target.threaded) _cacheMutex.acquire(); #end
				#if MODS_ALLOWED
				ensureModPathIndexedLocked(norm, lower, false);
				#end
				var hit:Bool = _modFilesLower.exists(lower) || _modKnownDirsLower.exists(lower);
				#if (sys && target.threaded) _cacheMutex.release(); #end
				return hit;
			}
		}
		#end
		return FileSystem.exists(path);
		#else
		return OpenFlAssets.exists(path);
		#end
	}

	inline public static function fastModOrDiskExists(path:String):Bool
	{
		#if winrt
		if (path != null && path.startsWith('assets/'))
			return false;
		return fastExists(path);
		#elseif sys
		return FileSystem.exists(path);
		#else
		return false;
		#end
	}

	public static function noteModPathChanged(path:String, existsNow:Bool, isDir:Bool):Void
	{
		#if (sys && winrt && MODS_ALLOWED)
		if (path == null || path.length == 0 || !_modRamReady)
			return;
		var norm:String = haxe.io.Path.removeTrailingSlashes(path.replace('\\', '/'));
		var lower:String = norm.toLowerCase();
		if (lower != _modRootLower && !lower.startsWith(_modRootLower + '/'))
			return;

		#if target.threaded _cacheMutex.acquire(); #end
		if (existsNow)
		{
			if (isDir)
			{
				_modKnownDirsLower.set(lower, true);
				if (!_modDirsLower.exists(lower))
					_modDirsLower.set(lower, []);
			}
			else
			{
				_modFilesLower.set(lower, true);
				_modTextCache.remove(lower);
			}
			var slashIdx:Int = norm.lastIndexOf('/');
			if (slashIdx > 0)
			{
				var parentLower:String = norm.substr(0, slashIdx).toLowerCase();
				var leaf:String = norm.substr(slashIdx + 1);
				if (leaf.length > 0 && (parentLower == _modRootLower || parentLower.startsWith(_modRootLower + '/')))
					addModChildLeafLocked(parentLower, leaf);
			}
		}
		else
		{
			_modFilesLower.remove(lower);
			_modKnownDirsLower.remove(lower);
			_indexedModDirsLower.remove(lower);
			_modDirsLower.remove(lower);
			_modDirChildSeen.remove(lower);
			_modTextCache.remove(lower);
			var slashIdx:Int = norm.lastIndexOf('/');
			if (slashIdx > 0)
			{
				var parentLower:String = norm.substr(0, slashIdx).toLowerCase();
				var leafLower:String = norm.substr(slashIdx + 1).toLowerCase();
				var arr:Array<String> = _modDirsLower.get(parentLower);
				if (arr != null)
				{
					for (i in 0...arr.length)
					{
						if (arr[i].toLowerCase() == leafLower)
						{
							arr.splice(i, 1);
							break;
						}
					}
				}
				var seen:Map<String, Bool> = _modDirChildSeen.get(parentLower);
				if (seen != null)
					seen.remove(leafLower);
			}
		}
		#if target.threaded _cacheMutex.release(); #end
		#end
	}

	public static function preindexActiveModAssets():Void
	{
		#if (winrt && MODS_ALLOWED)
		if (!_modRamReady)
			return;
		try
		{
			var candidates:Array<String> = [];
			if (Mods.currentModDirectory != null && Mods.currentModDirectory.length > 0)
				candidates.push(mods(Mods.currentModDirectory));
			for (mod in Mods.getGlobalMods())
				candidates.push(mods(mod));
			candidates.push(mods());

			var rootsToIndex:Array<String> = [];
			var seenLower:Map<String, Bool> = new Map();
			#if (sys && target.threaded) _cacheMutex.acquire(); #end
			for (root in candidates)
			{
				if (root == null || root.length == 0) continue;
				var cleanRoot:String = haxe.io.Path.removeTrailingSlashes(root.replace('\\', '/'));
				if (cleanRoot.length == 0) continue;
				var rootLower:String = cleanRoot.toLowerCase();
				if (seenLower.exists(rootLower) || _preindexedModRoots.exists(rootLower))
					continue;
				seenLower.set(rootLower, true);
				rootsToIndex.push(cleanRoot);
			}
			#if (sys && target.threaded) _cacheMutex.release(); #end

			if (rootsToIndex.length == 0)
				return;

			StorageUtil.preindexModRootsParallel(rootsToIndex);
			drainPendingModRamEntries();

			#if (sys && target.threaded) _cacheMutex.acquire(); #end
			for (cleanRoot in rootsToIndex)
				_preindexedModRoots.set(cleanRoot.toLowerCase(), true);
			#if (sys && target.threaded) _cacheMutex.release(); #end
		}
		catch (e:Dynamic) {}
		#end
	}

	public static function preindexActiveModVideos():Void
	{
		preindexActiveModAssets();
	}

	public static function fastIsDirectory(path:String):Bool
	{
		if (path == null || path.length == 0)
			return false;
		#if sys
		#if winrt
		var norm:String = haxe.io.Path.removeTrailingSlashes(path.replace('\\', '/'));
		if (norm.startsWith('Z:/xbox_usb_not_connected') || norm.startsWith('assets/'))
			return false;
		if (_modRamReady)
		{
			var lower:String = norm.toLowerCase();
			if (lower == _modRootLower || lower.startsWith(_modRootLower + '/'))
			{
				#if (sys && target.threaded) _cacheMutex.acquire(); #end
				#if MODS_ALLOWED
				ensureModPathIndexedLocked(norm, lower, false);
				#end
				var isDirHit:Bool = _modKnownDirsLower.exists(lower);
				#if (sys && target.threaded) _cacheMutex.release(); #end
				return isDirHit;
			}
		}
		#end
		return FileSystem.exists(path) && FileSystem.isDirectory(path);
		#else
		return false;
		#end
	}

	public static function getCachedText(path:String):String
	{
		#if sys
		#if winrt
		var norm:String = path.replace('\\', '/');
		var lower:String = norm.toLowerCase();
		if (_modRamReady && lower.startsWith(_modRootLower + '/'))
		{
			#if (sys && target.threaded) _cacheMutex.acquire(); #end
			if (_modTextCache.exists(lower))
			{
				var cached:String = _modTextCache.get(lower);
				#if (sys && target.threaded) _cacheMutex.release(); #end
				return cached;
			}
			#if (sys && target.threaded) _cacheMutex.release(); #end

			var content:String = File.getContent(path);
			if (content != null && content.length <= 2097152)
			{
				#if (sys && target.threaded) _cacheMutex.acquire(); #end
				_modTextCache.set(lower, content);
				#if (sys && target.threaded) _cacheMutex.release(); #end
			}
			return content;
		}
		#end
		return File.getContent(path);
		#else
		return Assets.getText(path);
		#end
	}

	public static function clearDirCache():Void
	{
		#if (sys && target.threaded) _cacheMutex.acquire(); #end
		_dirNodeCache.clear();
		#if (sys && target.threaded) _cacheMutex.release(); #end
	}

	#if flxanimate
	public static function loadAnimateAtlas(spr:FlxAnimate, folderOrImg:Dynamic, spriteJson:Dynamic = null, animationJson:Dynamic = null)
	{
		if(spr == null || folderOrImg == null) return;

		var changedAnimJson = false;
		var changedAtlasJson = false;
		var changedImage = false;
		
		if(spriteJson != null)
		{
			changedAtlasJson = true;
			if((spriteJson is String))
			{
				var sPath:String = cast(spriteJson, String).trim();
				var lowerS:String = sPath.toLowerCase();
				if(lowerS.endsWith('.json') || lowerS.endsWith('.xml'))
				{
					if(fastModOrDiskExists(sPath))
						spriteJson = getCachedText(sPath);
					else if(OpenFlAssets.exists(sPath, TEXT))
						spriteJson = Assets.getText(sPath);
				}
			}
		}

		if(animationJson != null) 
		{
			changedAnimJson = true;
			if((animationJson is String))
			{
				var aPath:String = cast(animationJson, String).trim();
				if(aPath.toLowerCase().endsWith('.json'))
				{
					if(fastModOrDiskExists(aPath))
						animationJson = getCachedText(aPath);
					else if(OpenFlAssets.exists(aPath, TEXT))
						animationJson = Assets.getText(aPath);
				}
			}
		}

		// is folder or image path
		if(Std.isOfType(folderOrImg, String))
		{
			var originalPath:String = folderOrImg;
			for (i in 0...10)
			{
				var st:String = '$i';
				if(i == 0) st = '';

				if(!changedAtlasJson)
				{
					spriteJson = getTextFromFile('images/$originalPath/spritemap$st.json');
					if(spriteJson != null)
					{
						//trace('found Sprite Json');
						changedImage = true;
						changedAtlasJson = true;
						folderOrImg = image('$originalPath/spritemap$st');
						break;
					}
				}
				else if(fileExists('images/$originalPath/spritemap$st.png', IMAGE))
				{
					//trace('found Sprite PNG');
					changedImage = true;
					folderOrImg = image('$originalPath/spritemap$st');
					break;
				}
			}

			if(!changedImage)
			{
				//trace('Changing folderOrImg to FlxGraphic');
				changedImage = true;
				folderOrImg = image(originalPath);
			}

			if(!changedAnimJson)
			{
				//trace('found Animation Json');
				changedAnimJson = true;
				animationJson = getTextFromFile('images/$originalPath/Animation.json');
			}
		}

		//trace(folderOrImg);
		//trace(spriteJson);
		//trace(animationJson);
		if(folderOrImg != null && spriteJson != null)
			spr.loadAtlasEx(folderOrImg, spriteJson, animationJson);
	}
	#end

	public static function readDirectory(directory:String):Array<String>
	{
		var dirs:Array<String> = [];
		#if MODS_ALLOWED
		#if winrt
		var normModDir:String = haxe.io.Path.removeTrailingSlashes(directory.replace('\\', '/'));
		var lowerModDir:String = normModDir.toLowerCase();
		if (_modRamReady && (lowerModDir == _modRootLower || lowerModDir.startsWith(_modRootLower + '/')))
		{
			#if (sys && target.threaded) _cacheMutex.acquire(); #end
			ensureModPathIndexedLocked(normModDir, lowerModDir, true);
			var cachedModEntries:Array<String> = _modDirsLower.get(lowerModDir);
			if (cachedModEntries != null)
			{
				for (entry in cachedModEntries)
					dirs.push(entry);
			}
			#if (sys && target.threaded) _cacheMutex.release(); #end
			return dirs;
		}
		#end
		if(fastIsDirectory(directory))
		{
			#if winrt
			for(entry in StorageUtil.safeReadDirectoryWin32(directory))
				if(!dirs.contains(entry))
					dirs.push(entry);
			#else
			for(entry in FileSystem.readDirectory(directory))
				if(!dirs.contains(entry))
					dirs.push(entry);
			#end
		}
		#end
		var normalized:String = haxe.io.Path.removeTrailingSlashes(directory.replace('\\', '/'));
		if(normalized.startsWith('assets/'))
		{
			#if (sys && target.threaded) _cacheMutex.acquire(); #end
			if(_assetsDirMap == null)
			{
				_assetsDirMap = new Map();
				for(asset in OpenFlAssets.list())
				{
					var cleanAsset:String = (asset.contains(':') ? asset.split(':')[1] : asset).replace('\\', '/');
					var parts:Array<String> = cleanAsset.split('/');
					var curDir:String = '';
					for(i in 0...parts.length - 1)
					{
						curDir = (i == 0) ? parts[0] : (curDir + '/' + parts[i]);
						var entry:String = parts[i + 1];
						var arr:Array<String> = _assetsDirMap.get(curDir);
						if(arr == null)
						{
							arr = [];
							_assetsDirMap.set(curDir, arr);
						}
						if(!arr.contains(entry))
							arr.push(entry);
					}
				}
			}
			var cachedEntries:Array<String> = _assetsDirMap.get(normalized);
			if(cachedEntries != null)
			{
				for(entryName in cachedEntries)
					if(!dirs.contains(entryName))
						dirs.push(entryName);
			}
			#if (sys && target.threaded) _cacheMutex.release(); #end
		}
		return dirs;
	}
}
