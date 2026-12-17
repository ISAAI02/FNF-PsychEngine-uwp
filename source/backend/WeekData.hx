package backend;

import lime.utils.Assets;
import openfl.utils.Assets as OpenFlAssets;
import haxe.Json;
#if (sys && target.threaded)
import sys.thread.Mutex;
import sys.thread.Thread;
#end

typedef WeekFile =
{
	// JSON variables
	var songs:Array<Dynamic>;
	var weekCharacters:Array<String>;
	var weekBackground:String;
	var weekBefore:String;
	var storyName:String;
	var weekName:String;
	var startUnlocked:Bool;
	var hiddenUntilUnlocked:Bool;
	var hideStoryMode:Bool;
	var hideFreeplay:Bool;
	var difficulties:String;
}

class WeekData {
	public static var weeksLoaded:Map<String, WeekData> = new Map<String, WeekData>();
	public static var weeksList:Array<String> = [];
	public static var parsedWeekFileCache:Map<String, WeekFile> = new Map<String, WeekFile>();
	public static var weeksDirty:Bool = true;
	private static var _lastLoadedStoryMode:Null<Bool> = null;
	#if (sys && target.threaded)
	private static var _weekCacheMutex:Mutex = new Mutex();
	#end

	public static function clearCache():Void
	{
		#if (sys && target.threaded) _weekCacheMutex.acquire(); #end
		parsedWeekFileCache.clear();
		_prewarmStarted = false;
		weeksDirty = true;
		_lastLoadedStoryMode = null;
		#if (sys && target.threaded) _weekCacheMutex.release(); #end
	}
	private static var _prewarmStarted:Bool = false;
	public var folder:String = '';

	// JSON variables
	public var songs:Array<Dynamic>;
	public var weekCharacters:Array<String>;
	public var weekBackground:String;
	public var weekBefore:String;
	public var storyName:String;
	public var weekName:String;
	public var startUnlocked:Bool;
	public var hiddenUntilUnlocked:Bool;
	public var hideStoryMode:Bool;
	public var hideFreeplay:Bool;
	public var difficulties:String;

	public var fileName:String;

	public static function createWeekFile():WeekFile {
		var weekFile:WeekFile = {
			songs: [["Bopeebo", "face", [146, 113, 253]], ["Fresh", "face", [146, 113, 253]], ["Dad Battle", "face", [146, 113, 253]]],
			#if BASE_GAME_FILES
			weekCharacters: ['dad', 'bf', 'gf'],
			#else
			weekCharacters: ['bf', 'bf', 'gf'],
			#end
			weekBackground: 'stage',
			weekBefore: 'tutorial',
			storyName: 'Your New Week',
			weekName: 'Custom Week',
			startUnlocked: true,
			hiddenUntilUnlocked: false,
			hideStoryMode: false,
			hideFreeplay: false,
			difficulties: ''
		};
		return weekFile;
	}

	public function new(weekFile:WeekFile, fileName:String) {
		this.songs = weekFile.songs;
		this.weekCharacters = weekFile.weekCharacters;
		this.weekBackground = weekFile.weekBackground;
		this.weekBefore = weekFile.weekBefore;
		this.storyName = weekFile.storyName;
		this.weekName = weekFile.weekName;
		this.startUnlocked = weekFile.startUnlocked;
		this.hiddenUntilUnlocked = weekFile.hiddenUntilUnlocked;
		this.hideStoryMode = weekFile.hideStoryMode;
		this.hideFreeplay = weekFile.hideFreeplay;
		this.difficulties = weekFile.difficulties;

		this.fileName = fileName;
	}

	public static function prewarmWeekFilesAsync():Void
	{
		#if (winrt && MODS_ALLOWED && target.threaded)
		_weekCacheMutex.acquire();
		if (_prewarmStarted)
		{
			_weekCacheMutex.release();
			return;
		}
		_prewarmStarted = true;
		_weekCacheMutex.release();

		var dirs:Array<String> = [Paths.mods()];
		for (mod in Mods.parseList().enabled)
			dirs.push(Paths.mods(mod + '/'));

		if (dirs.length == 0)
			return;

		var workMutex:Mutex = new Mutex();
		var nextDirIdx:Int = 0;
		var workerCount:Int = 1;

		var parseAndCacheWeek:String->Void = function(wkPath:String):Void
		{
			try
			{
				_weekCacheMutex.acquire();
				var alreadyParsed:Bool = parsedWeekFileCache.exists(wkPath);
				_weekCacheMutex.release();
				if (alreadyParsed)
					return;

				if (!Paths.fastModOrDiskExists(wkPath))
					return;
				var rawJson:String = Paths.getCachedText(wkPath);
				if (rawJson == null || rawJson.length == 0)
					return;

				var parsed:WeekFile = null;
				try {
					parsed = cast Json.parse(rawJson);
				} catch (_:Dynamic) {
					_weekCacheMutex.acquire();
					try { parsed = cast tjson.TJSON.parse(rawJson); } catch (_:Dynamic) {}
					_weekCacheMutex.release();
				}

				if (parsed != null)
				{
					_weekCacheMutex.acquire();
					parsedWeekFileCache.set(wkPath, parsed);
					_weekCacheMutex.release();
				}
			}
			catch (_:Dynamic) {}
		};

		for (_ in 0...workerCount)
		{
			Thread.create(function()
			{
				while (true)
				{
					workMutex.acquire();
					var idx:Int = nextDirIdx++;
					workMutex.release();
					if (idx >= dirs.length)
						break;

					var dir:String = dirs[idx];
					try
					{
						var packPath:String = dir + 'pack.json';
						if (Paths.fastExists(packPath))
							Paths.getCachedText(packPath);

						var achievePath:String = dir + 'data/achievements.json';
						if (Paths.fastExists(achievePath))
							Paths.getCachedText(achievePath);

						var weekDir:String = dir + 'weeks/';
						if (!Paths.fastExists(weekDir))
							continue;

						var listFile:String = weekDir + 'weekList.txt';
						if (Paths.fastExists(listFile))
						{
							var listTxt:String = Paths.getCachedText(listFile);
							if (listTxt != null)
							{
								for (line in listTxt.split('\n'))
								{
									var name:String = line.trim();
									if (name.length > 0)
										parseAndCacheWeek(weekDir + name + '.json');
								}
							}
						}

						for (file in Paths.readDirectory(weekDir))
						{
							if (file.endsWith('.json'))
							{
								var p:String = haxe.io.Path.join([weekDir, file]);
								if (!Paths.fastIsDirectory(p))
									parseAndCacheWeek(p);
							}
						}
					}
					catch (_:Dynamic) {}
				}
			});
		}
		#end
	}

	public static function reloadWeekFiles(isStoryMode:Null<Bool> = false)
	{
		if (!weeksDirty && _lastLoadedStoryMode == isStoryMode && weeksList.length > 0)
			return;

		weeksList = [];
		weeksLoaded.clear();
		#if MODS_ALLOWED
		var directories:Array<String> = [Paths.mods(), Paths.getSharedPath()];
		var originalLength:Int = directories.length;

		for (mod in Mods.parseList().enabled)
			directories.push(Paths.mods(mod + '/'));
		#else
		var directories:Array<String> = [Paths.getSharedPath()];
		var originalLength:Int = directories.length;
		#end

		var sexList:Array<String> = CoolUtil.coolTextFile(Paths.getSharedPath('weeks/weekList.txt'));
		for (i in 0...sexList.length) {
			for (j in 0...directories.length) {
				var fileToCheck:String = directories[j] + 'weeks/' + sexList[i] + '.json';
				if(!weeksLoaded.exists(sexList[i])) {
					#if MODS_ALLOWED
					if(!Paths.fastModOrDiskExists(fileToCheck) && !(fileToCheck.startsWith('assets/') && OpenFlAssets.exists(fileToCheck))) continue;
					#else
					if(!OpenFlAssets.exists(fileToCheck)) continue;
					#end
					var week:WeekFile = getWeekFile(fileToCheck);
					if(week != null) {
						var weekFile:WeekData = new WeekData(week, sexList[i]);

						#if MODS_ALLOWED
						if(j >= originalLength) {
							weekFile.folder = directories[j].substring(Paths.mods().length, directories[j].length-1);
						}
						#end

						if(weekFile != null && (isStoryMode == null || (isStoryMode && !weekFile.hideStoryMode) || (!isStoryMode && !weekFile.hideFreeplay))) {
							weeksLoaded.set(sexList[i], weekFile);
							weeksList.push(sexList[i]);
						}
					}
				}
			}
		}

		#if MODS_ALLOWED
		for (i in 0...directories.length) {
			var directory:String = directories[i] + 'weeks/';
			if(Paths.fastExists(directory)) {
				var listOfWeeks:Array<String> = CoolUtil.coolTextFile(directory + 'weekList.txt');
				for (daWeek in listOfWeeks)
				{
					var path:String = directory + daWeek + '.json';
					if(Paths.fastExists(path))
					{
						addWeek(daWeek, path, directories[i], i, originalLength);
					}
				}

				for (file in Paths.readDirectory(directory))
				{
					var path = haxe.io.Path.join([directory, file]);
					if (!Paths.fastIsDirectory(path) && file.endsWith('.json'))
					{
						addWeek(file.substr(0, file.length - 5), path, directories[i], i, originalLength);
					}
				}
			}
		}
		#end
		weeksDirty = false;
		_lastLoadedStoryMode = isStoryMode;
	}

	private static function addWeek(weekToCheck:String, path:String, directory:String, i:Int, originalLength:Int)
	{
		if(!weeksLoaded.exists(weekToCheck))
		{
			var week:WeekFile = getWeekFile(path);
			if(week != null)
			{
				var weekFile:WeekData = new WeekData(week, weekToCheck);
				if(i >= originalLength)
				{
					#if MODS_ALLOWED
					weekFile.folder = directory.substring(Paths.mods().length, directory.length-1);
					#end
				}
				if((PlayState.isStoryMode && !weekFile.hideStoryMode) || (!PlayState.isStoryMode && !weekFile.hideFreeplay))
				{
					weeksLoaded.set(weekToCheck, weekFile);
					weeksList.push(weekToCheck);
				}
			}
		}
	}

	private static function getWeekFile(path:String):WeekFile {
		#if (sys && target.threaded) _weekCacheMutex.acquire(); #end
		if (parsedWeekFileCache.exists(path))
		{
			var cached:WeekFile = parsedWeekFileCache.get(path);
			#if (sys && target.threaded) _weekCacheMutex.release(); #end
			return cached;
		}
		#if (sys && target.threaded) _weekCacheMutex.release(); #end

		var rawJson:String = null;
		#if MODS_ALLOWED
		if(Paths.fastModOrDiskExists(path)) {
			rawJson = Paths.getCachedText(path);
		}
		else if(OpenFlAssets.exists(path)) {
			rawJson = Assets.getText(path);
		}
		#else
		if(OpenFlAssets.exists(path)) {
			rawJson = Assets.getText(path);
		}
		#end

		var parsed:WeekFile = null;
		if(rawJson != null && rawJson.length > 0) {
			try {
				parsed = cast Json.parse(rawJson);
			} catch (_:Dynamic) {
				parsed = cast tjson.TJSON.parse(rawJson);
			}
		}
		#if (sys && target.threaded) _weekCacheMutex.acquire(); #end
		parsedWeekFileCache.set(path, parsed);
		#if (sys && target.threaded) _weekCacheMutex.release(); #end
		return parsed;
	}

	//   FUNCTIONS YOU WILL PROBABLY NEVER NEED TO USE

	//To use on PlayState.hx or Highscore stuff
	public static function getWeekFileName():String {
		return weeksList[PlayState.storyWeek];
	}

	//Used on LoadingState, nothing really too relevant
	public static function getCurrentWeek():WeekData {
		return weeksLoaded.get(weeksList[PlayState.storyWeek]);
	}

	public static function setDirectoryFromWeek(?data:WeekData = null) {
		Mods.currentModDirectory = '';
		if(data != null && data.folder != null && data.folder.length > 0) {
			Mods.currentModDirectory = data.folder;
		}
	}
}
