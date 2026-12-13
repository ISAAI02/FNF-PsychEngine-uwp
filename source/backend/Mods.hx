package backend;

import openfl.utils.Assets;

import haxe.Json;

typedef ModsList = {
	enabled:Array<String>,
	disabled:Array<String>,
	all:Array<String>
};

class Mods
{
	static public var currentModDirectory:String = '';
	public static final ignoreModFolders:Array<String> = [
		'characters',
		'custom_events',
		'custom_notetypes',
		'data',
		'songs',
		'music',
		'sounds',
		'shaders',
		'videos',
		'images',
		'stages',
		'weeks',
		'fonts',
		'scripts',
		'achievements'
	];

	private static var globalMods:Array<String> = [];

	inline public static function getGlobalMods()
		return globalMods;

	inline public static function pushGlobalMods() // prob a better way to do this but idc
	{
		globalMods = [];
		for(mod in parseList().enabled)
		{
			var pack:Dynamic = getPack(mod);
			if(pack != null && pack.runsGlobally) globalMods.push(mod);
		}
		return globalMods;
	}

	inline public static function getModDirectories():Array<String>
	{
		var list:Array<String> = [];
		#if MODS_ALLOWED
		var modsFolder:String = Paths.mods();
		if(Paths.fastExists(modsFolder)) {
			for (folder in Paths.readDirectory(modsFolder))
			{
				var path = haxe.io.Path.join([modsFolder, folder]);
				if (Paths.fastIsDirectory(path) && !ignoreModFolders.contains(folder.toLowerCase()) && !list.contains(folder))
					list.push(folder);
			}
		}
		#end
		return list;
	}
	
	inline public static function mergeAllTextsNamed(path:String, ?defaultDirectory:String = null, allowDuplicates:Bool = false)
	{
		if(defaultDirectory == null) defaultDirectory = Paths.getSharedPath();
		defaultDirectory = defaultDirectory.trim();
		if(!defaultDirectory.endsWith('/')) defaultDirectory += '/';
		if(!defaultDirectory.startsWith('assets/')) defaultDirectory = 'assets/$defaultDirectory';

		var mergedList:Array<String> = [];
		var paths:Array<String> = directoriesWithFile(defaultDirectory, path);

		var defaultPath:String = defaultDirectory + path;
		if(paths.contains(defaultPath))
		{
			paths.remove(defaultPath);
			paths.insert(0, defaultPath);
		}

		for (file in paths)
		{
			var list:Array<String> = CoolUtil.coolTextFile(file);
			for (value in list)
				if((allowDuplicates || !mergedList.contains(value)) && value.length > 0)
					mergedList.push(value);
		}
		return mergedList;
	}

	inline public static function directoriesWithFile(path:String, fileToFind:String, mods:Bool = true)
	{
		var foldersToCheck:Array<String> = [];
		//Main folder
		if(Paths.fastExists(path + fileToFind))
			foldersToCheck.push(path + fileToFind);

		// Week folder
		if(Paths.currentLevel != null && Paths.currentLevel != path)
		{
			var pth:String = Paths.getFolderPath(fileToFind, Paths.currentLevel);
			if(!foldersToCheck.contains(pth) && Paths.fastExists(pth))
				foldersToCheck.push(pth);
		}

		#if MODS_ALLOWED
		if(mods)
		{
			// Global mods first
			for(mod in Mods.getGlobalMods())
			{
				var folder:String = Paths.mods(mod + '/' + fileToFind);
				if(Paths.fastExists(folder) && !foldersToCheck.contains(folder)) foldersToCheck.push(folder);
			}

			// Then "PsychEngine/mods/" main folder
			var folder:String = Paths.mods(fileToFind);
			if(Paths.fastExists(folder) && !foldersToCheck.contains(folder)) foldersToCheck.push(Paths.mods(fileToFind));

			// And lastly, the loaded mod's folder
			if(Mods.currentModDirectory != null && Mods.currentModDirectory.length > 0)
			{
				var folder:String = Paths.mods(Mods.currentModDirectory + '/' + fileToFind);
				if(Paths.fastExists(folder) && !foldersToCheck.contains(folder)) foldersToCheck.push(folder);
			}
		}
		#end
		return foldersToCheck;
	}

	private static var _packCache:Map<String, Dynamic> = new Map();
	private static var _packChecked:Map<String, Bool> = new Map();

	public static function getPack(?folder:String = null):Dynamic
	{
		#if MODS_ALLOWED
		if(folder == null) folder = Mods.currentModDirectory;
		var key:String = (folder == null) ? '' : folder;
		if(_packChecked.exists(key))
			return _packCache.get(key);

		var parsed:Dynamic = null;
		var path = Paths.mods(folder + '/pack.json');
		if(Paths.fastExists(path)) {
			try {
				#if sys
				var rawJson:String = Paths.getCachedText(path);
				#else
				var rawJson:String = Assets.getText(path);
				#end
				if(rawJson != null && rawJson.length > 0) parsed = tjson.TJSON.parse(rawJson);
			} catch(e:Dynamic) {
				trace(e);
			}
		}
		_packChecked.set(key, true);
		_packCache.set(key, parsed);
		return parsed;
		#else
		return null;
		#end
	}

	public static var updatedOnState:Bool = false;
	private static var _cachedModsList:ModsList = null;

	public static function reloadModListOnce():Void
	{
		_cachedModsList = null;
		_packCache.clear();
		_packChecked.clear();
		#if ACHIEVEMENTS_ALLOWED
		Achievements.modsAchievementsDirty = true;
		#end
		WeekData.clearCache();
		updatedOnState = false;
		updateModList();
	}

	inline public static function parseList():ModsList {
		#if winrt
		if (_cachedModsList != null)
			return _cachedModsList;
		#end
		if(!updatedOnState) updateModList();
		var list:ModsList = {enabled: [], disabled: [], all: []};

		#if MODS_ALLOWED
		try {
			final modsListFile:String = #if winrt StorageUtil.getModsListPath() #elseif android StorageUtil.getExternalStorageDirectory() + 'modsList.txt' #else Sys.getCwd() + 'modsList.txt' #end;
			for (mod in CoolUtil.coolTextFile(modsListFile))
			{
				//trace('Mod: $mod');
				if(mod.trim().length < 1) continue;

				var dat = mod.split("|");
				list.all.push(dat[0]);
				if (dat[1] == "1")
					list.enabled.push(dat[0]);
				else
					list.disabled.push(dat[0]);
			}
		} catch(e) {
			trace(e);
		}
		#end
		#if winrt
		_cachedModsList = list;
		#end
		return list;
	}
	
	private static function updateModList()
	{
		#if MODS_ALLOWED
		Paths.clearDirCache();
		// Find all that are already ordered
		var list:Array<Array<Dynamic>> = [];
		var added:Array<String> = [];
		try {
			final modsListFile:String = #if winrt StorageUtil.getModsListPath() #elseif android StorageUtil.getExternalStorageDirectory() + 'modsList.txt' #else Sys.getCwd() + 'modsList.txt' #end;
			for (mod in CoolUtil.coolTextFile(modsListFile))
			{
				var dat:Array<String> = mod.split("|");
				var folder:String = dat[0];
				if(folder.trim().length > 0 && Paths.fastExists(Paths.mods(folder)) && Paths.fastIsDirectory(Paths.mods(folder)) && !added.contains(folder))
				{
					added.push(folder);
					list.push([folder, (dat[1] == "1")]);
				}
			}
		} catch(e) {
			trace(e);
		}
		
		// Scan for folders that aren't on modsList.txt yet
		for (folder in getModDirectories())
		{
			if(folder.trim().length > 0 && Paths.fastExists(Paths.mods(folder)) && Paths.fastIsDirectory(Paths.mods(folder)) &&
			!ignoreModFolders.contains(folder.toLowerCase()) && !added.contains(folder))
			{
				added.push(folder);
				list.push([folder, true]); //i like it false by default. -bb //Well, i like it True! -Shadow Mario (2022)
				//Shadow Mario (2023): What the fuck was bb thinking
			}
		}

		_packCache.clear();
		_packChecked.clear();
		#if ACHIEVEMENTS_ALLOWED
		Achievements.modsAchievementsDirty = true;
		#end
		WeekData.clearCache();

		// Now save file (only if changed, avoiding redundant synchronous writes)
		var fileStr:String = '';
		for (values in list)
		{
			if(fileStr.length > 0) fileStr += '\n';
			fileStr += values[0] + '|' + (values[1] ? '1' : '0');
		}

		#if winrt
		try {
			final modsListPath:String = StorageUtil.getModsListPath();
			var existingStr:String = null;
			try {
				if (FileSystem.exists(modsListPath))
					existingStr = File.getContent(modsListPath);
			} catch (e:Dynamic) {}
			if (existingStr != fileStr)
				File.saveContent(modsListPath, fileStr);
		} catch(e:Dynamic) { trace(e); }
		_cachedModsList = null;
		#else
		File.saveContent(#if android StorageUtil.getExternalStorageDirectory() + #else Sys.getCwd() + #end 'modsList.txt', fileStr);
		#end
		updatedOnState = true;
		Paths.clearDirCache();
		//trace('Saved modsList.txt');
		#end
	}

	public static function loadTopMod()
	{
		Mods.currentModDirectory = '';
		
		#if MODS_ALLOWED
		var list:Array<String> = Mods.parseList().enabled;
		if(list != null && list[0] != null)
			Mods.currentModDirectory = list[0];
		#end
		Paths.clearDirCache();
	}
}
