package states;

import lime.app.Future;
import sys.thread.FixedThreadPool;
import haxe.Json;
import lime.utils.Assets;
import openfl.display.BitmapData;
import openfl.utils.AssetType;
import openfl.utils.Assets as OpenFlAssets;
import flixel.graphics.FlxGraphic;
import flixel.system.FlxAssets;
import flixel.FlxState;

import flash.media.Sound;

import backend.Song;
import backend.StageData;
#if (winrt && MODS_ALLOWED)
import backend.SongAssetResolver;
#end
import objects.Character;

import sys.thread.Thread;
import sys.thread.Mutex;

import objects.Note;
import objects.NoteSplash;

#if HSCRIPT_ALLOWED
import psychlua.HScript;
import crowplexus.iris.Iris;
import crowplexus.hscript.Expr.Error as IrisError;
import crowplexus.hscript.Printer;
#end

class LoadingState extends MusicBeatState
{
	public static var loaded:Int = 0;
	public static var loadMax:Int = 0;

	static var originalBitmapKeys:Map<String, String> = [];
	static var requestedBitmaps:Map<String, BitmapData> = [];
	static var mutex:Mutex;
	static var threadPool:FixedThreadPool = null;

	#if winrt
	static var pendingUsbSongSync:Bool = false;
	static var hadUsbSongSyncThisLoad:Bool = false;
	static var maxUsbProgressRatio:Float = 0;
	var usbStatusText:FlxText;
	#end

	function new(target:FlxState, stopMusic:Bool)
	{
		this.target = target;
		this.stopMusic = stopMusic;
		
		super();
	}

	inline static public function loadAndSwitchState(target:FlxState, stopMusic = false, intrusive:Bool = true)
		MusicBeatState.switchState(getNextState(target, stopMusic, intrusive));
	
	var target:FlxState = null;
	var stopMusic:Bool = false;
	var dontUpdate:Bool = false;

	var barGroup:FlxSpriteGroup;
	var bar:FlxSprite;
	var barWidth:Int = 0;
	var intendedPercent:Float = 0;
	var curPercent:Float = 0;
	var stateChangeDelay:Float = 0;

	#if PSYCH_WATERMARKS
	var logo:FlxSprite;
	var pessy:FlxSprite;
	var loadingText:FlxText;

	var timePassed:Float;
	var shakeFl:Float;
	var shakeMult:Float = 0;
	
	var isSpinning:Bool = false;
	var spawnedPessy:Bool = false;
	var pressedTimes:Int = 0;
	#else
	var funkay:FlxSprite;
	#end

	#if HSCRIPT_ALLOWED
	var hscript:HScript;
	#end
	override function create()
	{
		persistentUpdate = true;
		barGroup = new FlxSpriteGroup();
		add(barGroup);

		var barBack:FlxSprite = new FlxSprite(0, 660).makeGraphic(1, 1, FlxColor.BLACK);
		barBack.scale.set(FlxG.width - 300, 25);
		barBack.updateHitbox();
		barBack.screenCenter(X);
		barGroup.add(barBack);

		bar = new FlxSprite(barBack.x + 5, barBack.y + 5).makeGraphic(1, 1, FlxColor.WHITE);
		bar.scale.set(0, 15);
		bar.updateHitbox();
		barGroup.add(bar);
		barWidth = Std.int(barBack.width - 10);

		#if HSCRIPT_ALLOWED
		if(#if winrt !pendingUsbSongSync && #end Mods.currentModDirectory != null && Mods.currentModDirectory.trim().length > 0)
		{
			var scriptPath:String = Paths.mods('${Mods.currentModDirectory}/data/LoadingScreen.hx'); //mods/My-Mod/data/LoadingScreen.hx
			if(Paths.fastModOrDiskExists(scriptPath))
			{
				try
				{
					hscript = new HScript(null, scriptPath);
					hscript.set('getLoaded', function() return loaded);
					hscript.set('getLoadMax', function() return loadMax);
					hscript.set('barBack', barBack);
					hscript.set('bar', bar);
	
					if(hscript.exists('onCreate'))
					{
						hscript.call('onCreate');
						trace('initialized hscript interp successfully: $scriptPath');
						return super.create();
					}
					else
					{
						trace('"$scriptPath" contains no \"onCreate" function, stopping script.');
					}
				}
				catch(e:IrisError)
				{
					var pos:HScriptInfos = cast {fileName: scriptPath, showLine: false};
					Iris.error(Printer.errorToString(e, false), pos);
					var hscript:HScript = cast (Iris.instances.get(scriptPath), HScript);
				}
				if(hscript != null) hscript.destroy();
				hscript = null;
			}
		}
		#end

		#if PSYCH_WATERMARKS // PSYCH LOADING SCREEN
		var bg = new FlxSprite().loadGraphic(Paths.image('menuDesat'));
		bg.antialiasing = ClientPrefs.data.antialiasing;
		bg.setGraphicSize(Std.int(FlxG.width));
		bg.color = 0xFFD16FFF;
		bg.updateHitbox();
		addBehindBar(bg);
	
		loadingText = new FlxText(520, 600, 400, Language.getPhrase('now_loading', 'Now Loading', ['...']), 32);
		loadingText.setFormat(Paths.font("vcr.ttf"), 32, FlxColor.WHITE, LEFT, OUTLINE_FAST, FlxColor.BLACK);
		loadingText.borderSize = 2;
		addBehindBar(loadingText);
	
		logo = new FlxSprite(0, 0).loadGraphic(Paths.image('loading_screen/icon'));
		logo.antialiasing = ClientPrefs.data.antialiasing;
		logo.scale.set(0.75, 0.75);
		logo.updateHitbox();
		logo.screenCenter();
		logo.x -= 50;
		logo.y -= 40;
		addBehindBar(logo);

		#else // BASE GAME LOADING SCREEN
		var bg = new FlxSprite().makeGraphic(1, 1, 0xFFCAFF4D);
		bg.scale.set(FlxG.width, FlxG.height);
		bg.updateHitbox();
		bg.screenCenter();
		addBehindBar(bg);

		funkay = new FlxSprite(0, 0).loadGraphic(Paths.image('funkay'));
		funkay.antialiasing = ClientPrefs.data.antialiasing;
		funkay.setGraphicSize(0, FlxG.height);
		funkay.updateHitbox();
		addBehindBar(funkay);
		#end
		#if winrt
		usbStatusText = new FlxText(150, 688, FlxG.width - 300, '', 18);
		usbStatusText.setFormat(Paths.font("vcr.ttf"), 18, 0xFFEAD9FF, CENTER, OUTLINE_FAST, FlxColor.BLACK);
		usbStatusText.borderSize = 1.5;
		addBehindBar(usbStatusText);
		#end
		super.create();

		if (stateChangeDelay <= 0 && checkLoaded())
		{
			dontUpdate = true;
			onLoad();
		}
	}

	function addBehindBar(obj:flixel.FlxBasic)
	{
		insert(members.indexOf(barGroup), obj);
	}

	var transitioning:Bool = false;
	override function update(elapsed:Float)
	{
		super.update(elapsed);
		if (dontUpdate) return;

		if (!transitioning)
		{
			#if winrt
			if (pendingUsbSongSync)
			{
				// Stream discovered paths into RAM cache simultaneously while USB scan & copy run!
				Paths.drainPendingModRamEntries();

				final syncState:Int = StorageUtil.getUSBLoadState();
				final stillScanning:Bool = StorageUtil.isUSBScanStillRunning();
				final total:Int = StorageUtil.getUSBTotalFiles();
				final done:Int = StorageUtil.getUSBDoneFiles();
				final curMod:String = StorageUtil.getUSBCurrentMod();
				final modLabel:String = (curMod != null && curMod.length > 0 && curMod != 'mods') ? curMod : 'mod';

				if (syncState != 2)
				{
					final cap:Float = stillScanning ? 0.85 : 1.0;
					final ratio:Float = (total > 0) ? (Math.max(0.0, Math.min(1.0, done / total)) * cap) : (stillScanning ? 0.08 : 1.0);
					maxUsbProgressRatio = Math.max(maxUsbProgressRatio, ratio);
					intendedPercent = 0.06 + (0.64 * maxUsbProgressRatio);
					if (usbStatusText != null)
					{
						usbStatusText.text = (total > 0)
							? 'Cargando recursos de la cancion desde USB: $modLabel ($done / $total)...'
							: 'Preparando recursos de la cancion: $modLabel...';
					}
				}
				else
				{
					pendingUsbSongSync = false;
					maxUsbProgressRatio = 1.0;
					if (usbStatusText != null)
						usbStatusText.text = 'Cargando recursos de la cancion...';
					Paths.finalizeModRamCache();
					runPrepareToSongInternal();
					intendedPercent = 0.72;
				}
			}
			else
			#end
			{
				if (!finishedLoading && checkLoaded())
				{
					if(stateChangeDelay <= 0)
					{
						transitioning = true;
						onLoad();
						return;
					}
					else stateChangeDelay = Math.max(0, stateChangeDelay - elapsed);
				}
				final rawLoadPct:Float = (!initialThreadCompleted && loadMax <= 0) ? 0.0 : ((loadMax > 0) ? (loaded / loadMax) : 1.0);
				#if winrt
				intendedPercent = hadUsbSongSyncThisLoad ? (0.70 + 0.30 * rawLoadPct) : rawLoadPct;
				#else
				intendedPercent = rawLoadPct;
				#end
			}
		}

		if (curPercent != intendedPercent)
		{
			if (Math.abs(curPercent - intendedPercent) < 0.001) curPercent = intendedPercent;
			else curPercent = FlxMath.lerp(intendedPercent, curPercent, Math.exp(-elapsed * 15));

			bar.scale.x = barWidth * curPercent;
			bar.updateHitbox();
		}
		
		#if HSCRIPT_ALLOWED
		if(hscript != null)
		{
			if(hscript.exists('onUpdate')) hscript.call('onUpdate', [elapsed]);
			return;
		}
		#end

		#if PSYCH_WATERMARKS // PSYCH LOADING SCREEN
		timePassed += elapsed;
		shakeFl += elapsed * 3000;
		var dots:String = '';
		switch(Math.floor(timePassed % 1 * 3))
		{
			case 0:
				dots = '.';
			case 1:
				dots = '..';
			case 2:
				dots = '...';
		}
		loadingText.text = Language.getPhrase('now_loading', 'Now Loading{1}', [dots]);

		if(!spawnedPessy)
		{
			if(!transitioning && controls.ACCEPT)
			{
				shakeMult = 1;
				FlxG.sound.play(Paths.sound('cancelMenu'));
				pressedTimes++;
			}
			shakeMult = Math.max(0, shakeMult - elapsed * 5);
			logo.offset.x = Math.sin(shakeFl * Math.PI / 180) * shakeMult * 100;

			if(pressedTimes >= 5)
			{
				FlxG.camera.fade(0xAAFFFFFF, 0.5, true);
				logo.visible = false;
				spawnedPessy = true;
				stateChangeDelay = 5;
				FlxG.sound.play(Paths.sound('secret'));

				pessy = new FlxSprite(700, 140);
				pessy.frames = Paths.getSparrowAtlas('loading_screen/pessy');
				pessy.animation.addByPrefix('run', 'run', 24, true);
				pessy.animation.addByPrefix('spin', 'spin', 24, true);
				pessy.antialiasing = ClientPrefs.data.antialiasing;
				pessy.flipX = (logo.offset.x > 0);
				pessy.visible = false;

				new FlxTimer().start(0.01, function(tmr:FlxTimer) {
					pessy.x = FlxG.width + 200;
					pessy.velocity.x = -1100;
					if(pessy.flipX)
					{
						pessy.x = -pessy.width - 200;
						pessy.velocity.x *= -1;
					}
		
					pessy.visible = true;
					pessy.animation.play('run', true);
					#if ACHIEVEMENTS_ALLOWED Achievements.unlock('pessy_easter_egg'); #end
					
					insert(members.indexOf(loadingText), pessy);
				});
			}
		}
		else if(!isSpinning && (pessy.flipX && pessy.x > FlxG.width) || (!pessy.flipX && pessy.x < -pessy.width))
		{
			isSpinning = true;
			pessy.animation.play('spin', true);
			pessy.flipX = false;
			pessy.x = 500;
			pessy.y = FlxG.height + 500;
			pessy.velocity.x = 0;
			FlxTween.tween(pessy, {y: 10}, 0.65, {ease: FlxEase.quadOut});
		}
		#end
	}

	#if HSCRIPT_ALLOWED
	override function destroy()
	{
		if(hscript != null)
		{
			if(hscript.exists('onDestroy')) hscript.call('onDestroy');
			hscript.destroy();
		}
		hscript = null;
		super.destroy();
	}
	#end
	
	var finishedLoading:Bool = false;
	function onLoad()
	{
		_loaded();

		if (stopMusic && FlxG.sound.music != null)
			FlxG.sound.music.stop();

		FlxG.camera.visible = false;
		MusicBeatState.switchState(target);
		transitioning = true;
		finishedLoading = true;
	}

	static function _loaded()
	{
		loaded = 0;
		loadMax = 0;
		initialThreadCompleted = true;
		isIntrusive = false;
		#if winrt
		pendingUsbSongSync = false;
		hadUsbSongSyncThisLoad = false;
		maxUsbProgressRatio = 0;
		#end

		FlxTransitionableState.skipNextTransIn = true;
		if (threadPool != null) threadPool.shutdown(); // kill all workers safely
		threadPool = null;
		mutex = null;
	}

	static function pumpPendingBitmapsToGPU(maxPerFrame:Int = 2):Bool
	{
		if (mutex == null)
			return false;

		var batch:Array<{origKey:String, bmp:BitmapData}> = [];
		mutex.acquire();
		for (key => bitmap in requestedBitmaps)
		{
			var origKey:String = originalBitmapKeys.get(key);
			requestedBitmaps.remove(key);
			originalBitmapKeys.remove(key);
			batch.push({origKey: origKey, bmp: bitmap});
			if (batch.length >= maxPerFrame)
				break;
		}
		var hasMore:Bool = false;
		for (_ in requestedBitmaps.keys())
		{
			hasMore = true;
			break;
		}
		mutex.release();

		for (item in batch)
		{
			if (item.bmp != null && item.origKey != null && Paths.cacheBitmap(item.origKey, item.bmp) != null) {}
			else trace('failed to cache image ${item.origKey}');
		}
		return hasMore;
	}

	public static function checkLoaded():Bool
	{
		#if winrt
		if (pendingUsbSongSync)
			return false;
		#end
		if (loaded < loadMax || !initialThreadCompleted)
			return false;

		if (pumpPendingBitmapsToGPU(isIntrusive ? 2 : 9999))
			return false;

		// trace('we checked if loaded');
		return true;
	}

	public static function loadNextDirectory()
	{
		var directory:String = 'shared';
		var weekDir:String = StageData.forceNextDirectory;
		StageData.forceNextDirectory = null;

		if (weekDir != null && weekDir.length > 0 && weekDir != '') directory = weekDir;

		Paths.setCurrentLevel(directory);
		trace('Setting asset folder to ' + directory);
	}

	static var isIntrusive:Bool = false;
	static function getNextState(target:FlxState, stopMusic = false, intrusive:Bool = true):FlxState
	{
		#if !SHOW_LOADING_SCREEN
		intrusive = false;
		#end

		#if winrt
		if (!pendingUsbSongSync && PlayState.SONG != null && Std.isOfType(target, PlayState))
		{
			var targets = collectActiveModsAndSongs();
			if (StorageUtil.needsSongModSync(targets.mods, targets.songs))
			{
				var songAssets:Array<String> = SongAssetResolver.buildSongAssetTargets();
				pendingUsbSongSync = true;
				hadUsbSongSyncThisLoad = true;
				maxUsbProgressRatio = 0;
				initialThreadCompleted = false;
				loaded = 0;
				loadMax = 100;
				StorageUtil.startSongModSync(targets.mods, targets.songs, songAssets);
			}
		}
		if (pendingUsbSongSync)
			intrusive = true;
		#end

		LoadingState.isIntrusive = intrusive;
		_startPool();
		loadNextDirectory();

		if(intrusive)
			return new LoadingState(target, stopMusic);
		
		if (stopMusic && FlxG.sound.music != null)
			FlxG.sound.music.stop();

		while(true)
		{
			if(checkLoaded())
			{
				_loaded();
				break;
			}
			else Sys.sleep(0.001);
		}
		return target;
	}

	static var imagesToPrepare:Array<String> = [];
	static var soundsToPrepare:Array<String> = [];
	static var musicToPrepare:Array<String> = [];
	static var songsToPrepare:Array<String> = [];
	public static function prepare(images:Array<String> = null, sounds:Array<String> = null, music:Array<String> = null)
	{
		if (images != null) imagesToPrepare = imagesToPrepare.concat(images);
		if (sounds != null) soundsToPrepare = soundsToPrepare.concat(sounds);
		if (music != null) musicToPrepare = musicToPrepare.concat(music);
	}

	static var initialThreadCompleted:Bool = true;
	static var dontPreloadDefaultVoices:Bool = false;
	static var charPrepMutex:Mutex = null;
	static var _prepGen:Int = 0;
	static var _songPrewarmFolder:String = '';
	static var _songPrewarmStage:String = '';
	static var _songPrewarmRoots:Array<String> = [];
	static function _startPool()
	{
		if (threadPool != null) return;
		#if MULTITHREADED_LOADING
		#if winrt
		var threadCount:Int = Std.int(Math.min(6, Math.max(2, CoolUtil.getCPUThreadsCount() - 2)));
		#else
		// Due to the Main thread and Discord thread, we decrease it by 2.
		var threadCount:Int = Std.int(Math.max(1, CoolUtil.getCPUThreadsCount() - #if DISCORD_ALLOWED 2 #else 1 #end));
		#end
		#else
		var threadCount:Int = 1;
		#end
		threadPool = new FixedThreadPool(threadCount);
	}

	#if winrt
	static function collectActiveModsAndSongs():{mods:Array<String>, songs:Array<String>}
	{
		var modsToSync:Array<String> = [];
		if (Mods.currentModDirectory != null && Mods.currentModDirectory.trim().length > 0)
			modsToSync.push(Mods.currentModDirectory.trim());
		for (gm in Mods.getGlobalMods())
			if (gm != null && gm.trim().length > 0 && !modsToSync.contains(gm.trim()))
				modsToSync.push(gm.trim());

		var songsToSync:Array<String> = [];
		inline function addSongCandidate(raw:String):Void
		{
			if (raw == null) return;
			var trimmed:String = raw.trim();
			if (trimmed.length == 0) return;
			var formatted:String = Paths.formatToSongPath(trimmed);
			if (formatted.length > 0 && !songsToSync.contains(formatted))
				songsToSync.push(formatted);
			var lower:String = trimmed.toLowerCase();
			if (lower.length > 0 && !songsToSync.contains(lower))
				songsToSync.push(lower);
		}
		addSongCandidate(Song.loadedSongName);
		if (PlayState.SONG != null)
			addSongCandidate(PlayState.SONG.song);

		return {mods: modsToSync, songs: songsToSync};
	}
	#end

	public static function prepareToSong()
	{
		if(PlayState.SONG == null)
		{
			_prepGen++;
			imagesToPrepare = [];
			soundsToPrepare = [];
			musicToPrepare = [];
			songsToPrepare = [];
			loaded = 0;
			loadMax = 0;
			initialThreadCompleted = true;
			isIntrusive = false;
			#if winrt
			pendingUsbSongSync = false;
			hadUsbSongSyncThisLoad = false;
			#end
			return;
		}

		#if winrt
		StorageUtil.setUSBKeepAliveMode(2);
		var targets = collectActiveModsAndSongs();
		if (StorageUtil.needsSongModSync(targets.mods, targets.songs))
		{
			_prepGen++;
			var songAssets:Array<String> = SongAssetResolver.buildSongAssetTargets();
			imagesToPrepare = [];
			soundsToPrepare = [];
			musicToPrepare = [];
			songsToPrepare = [];
			loaded = 0;
			loadMax = 100;
			initialThreadCompleted = false;
			pendingUsbSongSync = true;
			hadUsbSongSyncThisLoad = true;
			maxUsbProgressRatio = 0;
			StorageUtil.startSongModSync(targets.mods, targets.songs, songAssets);
			return;
		}
		pendingUsbSongSync = false;
		hadUsbSongSyncThisLoad = false;
		maxUsbProgressRatio = 0;
		#end

		runPrepareToSongInternal();
	}

	static function runPrepareToSongInternal()
	{
		if (PlayState.SONG == null)
		{
			_prepGen++;
			initialThreadCompleted = true;
			return;
		}

		_startPool();
		imagesToPrepare = [];
		soundsToPrepare = [];
		musicToPrepare = [];
		songsToPrepare = [];
		loaded = 0;
		loadMax = 0;

		final myGen:Int = ++_prepGen;
		final runAsync:Bool = #if (SHOW_LOADING_SCREEN && target.threaded) true #else isIntrusive #end;
		initialThreadCompleted = false;
		var prepMutex:Mutex = new Mutex();
		charPrepMutex = prepMutex;
		var threadsCompleted:Int = 0;
		var threadsMax:Int = 0;
		function completedThread()
		{
			if (myGen != _prepGen)
				return;
			prepMutex.acquire();
			threadsCompleted++;
			var allDone:Bool = (threadsCompleted == threadsMax);
			prepMutex.release();
			if(allDone && myGen == _prepGen)
			{
				clearInvalids();
				startThreads();
				initialThreadCompleted = true;
			}
		}

		var song:SwagSong = PlayState.SONG;
		var folder:String = Paths.formatToSongPath(Song.loadedSongName);
		_songPrewarmFolder = folder;
		_songPrewarmStage = (song.stage != null) ? song.stage : '';
		#if (winrt && MODS_ALLOWED)
		var capturedRoots:Array<String> = [];
		if (Mods.currentModDirectory != null && Mods.currentModDirectory.length > 0)
			capturedRoots.push(Paths.mods(Mods.currentModDirectory));
		for (gm in Mods.getGlobalMods())
		{
			var gp:String = Paths.mods(gm);
			if (gp != null && !capturedRoots.contains(gp))
				capturedRoots.push(gp);
		}
		var baseModRoot:String = Paths.mods();
		if (baseModRoot != null && !capturedRoots.contains(baseModRoot))
			capturedRoots.push(baseModRoot);
		_songPrewarmRoots = capturedRoots;
		#else
		_songPrewarmRoots = [];
		#end
		new Future<Bool>(() -> {
			if (myGen != _prepGen)
				return false;
			#if (winrt && MODS_ALLOWED)
			Paths.preindexActiveModAssets();
			#end
			if (myGen != _prepGen)
				return false;
			// LOAD NOTE IMAGE
			var noteSkin:String = Note.defaultNoteSkin;
			if(PlayState.SONG.arrowSkin != null && PlayState.SONG.arrowSkin.length > 1) noteSkin = PlayState.SONG.arrowSkin;
	
			var customSkin:String = noteSkin + Note.getNoteSkinPostfix();
			if(Paths.fileExists('images/$customSkin.png', IMAGE)) noteSkin = customSkin;
			imagesToPrepare.push(noteSkin);
			//

			// LOAD NOTE SPLASH IMAGE
			var noteSplash:String = NoteSplash.defaultNoteSplash;
			if(PlayState.SONG.splashSkin != null && PlayState.SONG.splashSkin.length > 0) noteSplash = PlayState.SONG.splashSkin;
			else noteSplash += NoteSplash.getSplashSkinPostfix();
			imagesToPrepare.push(noteSplash);

			try
			{
				var path:String = Paths.json('$folder/preload');
				var json:Dynamic = null;

				#if MODS_ALLOWED
				var moddyFile:String = Paths.modsJson('$folder/preload');
				if (Paths.fastModOrDiskExists(moddyFile)) json = Json.parse(Paths.getCachedText(moddyFile));
				else if (Paths.fastModOrDiskExists(path)) json = Json.parse(Paths.getCachedText(path));
				else if (OpenFlAssets.exists(path, TEXT)) json = Json.parse(Assets.getText(path));
				#else
				json = Json.parse(Assets.getText(path));
				#end

				if(json != null)
				{
					var imgs:Array<String> = [];
					var snds:Array<String> = [];
					var mscs:Array<String> = [];
					for (asset in Reflect.fields(json))
					{
						var filters:Int = Reflect.field(json, asset);
						var asset:String = asset.trim();

						if(filters < 0 || StageData.validateVisibility(filters))
						{
							if(asset.startsWith('images/'))
								imgs.push(asset.substr('images/'.length));
							else if(asset.startsWith('sounds/'))
								snds.push(asset.substr('sounds/'.length));
							else if(asset.startsWith('music/'))
								mscs.push(asset.substr('music/'.length));
						}
					}
					prepare(imgs, snds, mscs);
				}
			}
			catch(e:Dynamic) {}
			return true;
		}, runAsync)
		.then((_) -> new Future<Bool>(() -> {
			if (myGen != _prepGen)
				return false;
			if (song.stage == null || song.stage.length < 1)
				song.stage = StageData.vanillaSongStage(folder);
			_songPrewarmStage = song.stage;

			var stageData:StageFile = StageData.getStageFile(song.stage);
			if (stageData != null)
			{
				var imgs:Array<String> = [];
				var snds:Array<String> = [];
				var mscs:Array<String> = [];
				if(stageData.preload != null)
				{
					for (asset in Reflect.fields(stageData.preload))
					{
						var filters:Int = Reflect.field(stageData.preload, asset);
						var asset:String = asset.trim();

						if(filters < 0 || StageData.validateVisibility(filters))
						{
							if(asset.startsWith('images/'))
								imgs.push(asset.substr('images/'.length));
							else if(asset.startsWith('sounds/'))
								snds.push(asset.substr('sounds/'.length));
							else if(asset.startsWith('music/'))
								mscs.push(asset.substr('music/'.length));
						}
					}
				}
				
				if (stageData.objects != null)
				{
					for (sprite in stageData.objects)
					{
						if(sprite.type == 'sprite' || sprite.type == 'animatedSprite')
							if((sprite.filters < 0 || StageData.validateVisibility(sprite.filters)) && !imgs.contains(sprite.image))
								imgs.push(sprite.image);
					}
				}
				prepare(imgs, snds, mscs);
			}

			// Preload HUD, countdown, rating & combo popups, and miss/hit SFX during LoadingState
			// so song start and the very first note hit have 0ms decode/lookup overhead!
			var isPixelUI:Bool = (stageData != null && stageData.isPixelStage);
			var hudImgs:Array<String> = ['healthBar', 'timeBar'];
			var hudSnds:Array<String> = ['missnote1', 'missnote2', 'missnote3'];
			if (ClientPrefs.data != null && ClientPrefs.data.hitsoundVolume > 0)
				hudSnds.push('hitsound');

			if (isPixelUI)
			{
				for (pImg in ['ready', 'set', 'date', 'sick', 'good', 'bad', 'shit', 'combo'])
					hudImgs.push('pixelUI/$pImg-pixel');
				for (n in 0...10)
					hudImgs.push('pixelUI/num$n-pixel');
				for (pSnd in ['intro3-pixel', 'intro2-pixel', 'intro1-pixel', 'introGo-pixel'])
					hudSnds.push(pSnd);
			}
			else
			{
				for (nImg in ['ready', 'set', 'go', 'sick', 'good', 'bad', 'shit', 'combo'])
					hudImgs.push(nImg);
				for (n in 0...10)
					hudImgs.push('num$n');
				for (nSnd in ['intro3', 'intro2', 'intro1', 'introGo'])
					hudSnds.push(nSnd);
			}
			prepare(hudImgs, hudSnds, null);

			var pauseSong:String = Paths.formatToSongPath(ClientPrefs.data.pauseMusic);
			if (pauseSong != null && pauseSong.length > 0 && pauseSong != 'none' && !musicToPrepare.contains(pauseSong))
				musicToPrepare.push(pauseSong);

			songsToPrepare.push('$folder/Inst');

			var player1:String = song.player1;
			var player2:String = song.player2;
			var gfVersion:String = song.gfVersion;
			var prefixVocals:String = song.needsVoices ? '$folder/Voices' : null;
			if (gfVersion == null) gfVersion = 'gf';

			dontPreloadDefaultVoices = false;
			preloadCharacter(player1, prefixVocals);
			if (!dontPreloadDefaultVoices && prefixVocals != null)
			{
				if(Paths.fileExists('$prefixVocals-Player.${Paths.SOUND_EXT}', SOUND, false, 'songs') && Paths.fileExists('$prefixVocals-Opponent.${Paths.SOUND_EXT}', SOUND, false, 'songs'))
				{
					songsToPrepare.push('$prefixVocals-Player');
					songsToPrepare.push('$prefixVocals-Opponent');
				}
				else if(Paths.fileExists('$prefixVocals.${Paths.SOUND_EXT}', SOUND, false, 'songs'))
					songsToPrepare.push(prefixVocals);
			}

			var loadP2:Bool = (player2 != player1);
			var loadGF:Bool = ((stageData == null || !stageData.hide_girlfriend) && gfVersion != player2 && gfVersion != player1);
			if (loadP2) threadsMax++;
			if (loadGF) threadsMax++;

			if (loadP2)
			{
				threadPool.run(() -> {
					try { preloadCharacter(player2, prefixVocals); } catch (e:Dynamic) {}
					completedThread();
				});
			}
			if (loadGF)
			{
				threadPool.run(() -> {
					try { preloadCharacter(gfVersion); } catch (e:Dynamic) {}
					completedThread();
				});
			}

			if(threadsMax == 0 && myGen == _prepGen)
			{
				clearInvalids();
				startThreads();
				initialThreadCompleted = true;
			}
			return true;
		}, runAsync))
		.onError((err:Dynamic) -> {
			trace('ERROR! while preparing song: $err');
		});
	}

	public static function clearInvalids()
	{
		clearInvalidFrom(imagesToPrepare, 'images', '.png', IMAGE);
		clearInvalidFrom(soundsToPrepare, 'sounds', '.${Paths.SOUND_EXT}', SOUND);
		clearInvalidFrom(musicToPrepare, 'music', '.${Paths.SOUND_EXT}', SOUND);
		clearInvalidFrom(songsToPrepare, 'songs', '.${Paths.SOUND_EXT}', SOUND, 'songs');

		for (arr in [imagesToPrepare, soundsToPrepare, musicToPrepare, songsToPrepare])
			while (arr.contains(null))
				arr.remove(null);
	}

	static function clearInvalidFrom(arr:Array<String>, prefix:String, ext:String, type:AssetType, ?parentFolder:String = null)
	{
		for (folder in arr.copy())
		{
			var nam:String = folder.trim();
			if(nam.endsWith('/'))
			{
				for (subfolder in Mods.directoriesWithFile(Paths.getSharedPath(), '$prefix/$nam'))
				{
					for (file in Paths.readDirectory(subfolder))
					{
						if(file.endsWith(ext))
						{
							var toAdd:String = nam + haxe.io.Path.withoutExtension(file);
							if(!arr.contains(toAdd)) arr.push(toAdd);
						}
					}
				}

				//trace('Folder detected! ' + folder);
			}
		}

		var i:Int = 0;
		while(i < arr.length)
		{

			var member:String = arr[i];
			var myKey = '$prefix/$member$ext';
			if(parentFolder == 'songs') myKey = '$member$ext';

			//trace('attempting on $prefix: $myKey');
			var doTrace:Bool = false;
			if(member.endsWith('/') || (!Paths.fileExists(myKey, type, false, parentFolder) && (doTrace = true)))
			{
				arr.remove(member);
				if(doTrace) trace('Removed invalid $prefix: $member');
			}
			else i++;
		}
	}

	public static function startThreads()
	{
		mutex = new Mutex();
		#if (winrt && MODS_ALLOWED)
		loadMax = imagesToPrepare.length + soundsToPrepare.length + musicToPrepare.length + songsToPrepare.length + 1;
		#else
		loadMax = imagesToPrepare.length + soundsToPrepare.length + musicToPrepare.length + songsToPrepare.length;
		#end
		loaded = 0;

		//then start threads
		_threadFunc();
	}

	#if (winrt && MODS_ALLOWED)
	static function prewarmSongScriptsAndXmls(roots:Array<String>, songFolder:String, stageName:String, imgKeys:Array<String>):Bool
	{
		try
		{
			inline function prewarmDirScripts(dir:String, depth:Int, maxDepth:Int):Void
			{
				if (depth > maxDepth || !Paths.fastIsDirectory(dir))
					return;
				for (entry in Paths.readDirectory(dir))
				{
					var child:String = dir + '/' + entry;
					if (Paths.fastIsDirectory(child))
					{
						if (depth < maxDepth)
						{
							for (subEntry in Paths.readDirectory(child))
							{
								var subChild:String = child + '/' + subEntry;
								if (!Paths.fastIsDirectory(subChild))
								{
									var sl:String = subEntry.toLowerCase();
									if (sl.endsWith('.lua') || sl.endsWith('.hx') || sl.endsWith('.json') || sl.endsWith('.txt'))
										try { Paths.getCachedText(subChild); } catch (_:Dynamic) {}
								}
							}
						}
					}
					else
					{
						var lower:String = entry.toLowerCase();
						if (lower.endsWith('.lua') || lower.endsWith('.hx') || lower.endsWith('.json') || lower.endsWith('.txt'))
							try { Paths.getCachedText(child); } catch (_:Dynamic) {}
					}
				}
			}

			for (rawRoot in roots)
			{
				if (rawRoot == null || rawRoot.length == 0) continue;
				var root:String = haxe.io.Path.removeTrailingSlashes(rawRoot.replace('\\', '/'));
				if (!Paths.fastIsDirectory(root)) continue;

				if (songFolder != null && songFolder.length > 0)
					prewarmDirScripts(root + '/data/' + songFolder, 0, 1);

				prewarmDirScripts(root + '/scripts', 0, 2);
				prewarmDirScripts(root + '/custom_events', 0, 1);
				prewarmDirScripts(root + '/custom_notetypes', 0, 1);

				if (stageName != null && stageName.length > 0)
				{
					for (ext in ['.json', '.lua', '.hx'])
					{
						var sp:String = root + '/stages/' + stageName + ext;
						if (Paths.fastExists(sp))
							try { Paths.getCachedText(sp); } catch (_:Dynamic) {}
					}
				}

				for (imgKey in imgKeys)
				{
					if (imgKey == null || imgKey.length == 0) continue;
					var xp:String = root + '/images/' + imgKey + '.xml';
					if (Paths.fastExists(xp))
						try { Paths.getCachedText(xp); } catch (_:Dynamic) {}
				}
			}
		}
		catch (_:Dynamic) {}
		return true;
	}
	#end

	static function _threadFunc()
	{
		_startPool();
		#if (winrt && MODS_ALLOWED)
		final prewarmRoots:Array<String> = _songPrewarmRoots.copy();
		final prewarmSong:String = _songPrewarmFolder;
		final prewarmStage:String = _songPrewarmStage;
		final prewarmImgs:Array<String> = imagesToPrepare.copy();
		initThread(() -> prewarmSongScriptsAndXmls(prewarmRoots, prewarmSong, prewarmStage, prewarmImgs), 'mod scripts/xmls');
		#end
		for (sound in soundsToPrepare) initThread(() -> preloadSound('sounds/$sound'), 'sound $sound');
		for (music in musicToPrepare) initThread(() -> preloadSound('music/$music'), 'music $music');
		for (song in songsToPrepare) initThread(() -> preloadSound(song, 'songs', true, false), 'song $song');

		// for images, they get to have their own thread
		for (image in imagesToPrepare) initThread(() -> preloadGraphic(image), 'image $image');
	}

	static function initThread(func:Void->Dynamic, traceData:String)
	{
		// trace('scheduled $func in threadPool');
		#if debug
		var threadSchedule = Sys.time();
		#end
		threadPool.run(() -> {
			#if debug
			var threadStart = Sys.time();
			trace('$traceData took ${threadStart - threadSchedule}s to start preloading');
			#end

			try {
				if (func() != null) {
					#if debug
					var diff = Sys.time() - threadStart;
					trace('finished preloading $traceData in ${diff}s');
					#end
				} else trace('ERROR! fail on preloading $traceData ');
			}
			catch(e:Dynamic) {
				trace('ERROR! fail on preloading $traceData: $e');
			}
			mutex.acquire();
			loaded++;
			mutex.release();
		});
	}

	inline private static function preloadCharacter(char:String, ?prefixVocals:String)
	{
		try
		{
			var path:String = Paths.getPath('characters/$char.json', TEXT);
			#if MODS_ALLOWED
			var rawChar:String = Paths.fastModOrDiskExists(path) ? Paths.getCachedText(path) : Assets.getText(path);
			var character:Dynamic = Json.parse(rawChar);
			#else
			var character:Dynamic = Json.parse(Assets.getText(path));
			#end

			var isAnimateAtlas:Bool = false;
			var img:String = character.image;
			img = img.trim();
			#if flxanimate
			var animToFind:String = Paths.getPath('images/$img/Animation.json', TEXT);
			if (#if MODS_ALLOWED Paths.fastModOrDiskExists(animToFind) || #end Assets.exists(animToFind))
				isAnimateAtlas = true;
			#end

			var foundImgs:Array<String> = [];
			if(!isAnimateAtlas)
			{
				var split:Array<String> = img.split(',');
				for (file in split)
				{
					foundImgs.push(file.trim());
				}
			}
			#if flxanimate
			else
			{
				for (i in 0...10)
				{
					var st:String = '$i';
					if(i == 0) st = '';
	
					if(Paths.fileExists('images/$img/spritemap$st.png', IMAGE))
					{
						//trace('found Sprite PNG');
						foundImgs.push('$img/spritemap$st');
						break;
					}
				}
			}
			#end

			var customVocal:String = null;
			if (prefixVocals != null && character.vocals_file != null && character.vocals_file.length > 0)
			{
				customVocal = prefixVocals + "-" + character.vocals_file;
				if(char == PlayState.SONG.player1) dontPreloadDefaultVoices = true;
			}

			if (charPrepMutex != null) charPrepMutex.acquire();
			for (fi in foundImgs)
				imagesToPrepare.push(fi);
			if (customVocal != null)
				songsToPrepare.push(customVocal);
			if (charPrepMutex != null) charPrepMutex.release();
		}
		catch(e:haxe.Exception)
		{
			trace(e.details());
		}
	}

	// thread safe sound loader
	static function preloadSound(key:String, ?path:String, ?modsAllowed:Bool = true, ?beepOnNull:Bool = true):Null<Sound>
	{
		var file:String = Paths.getPath(Language.getFileTranslation(key) + '.${Paths.SOUND_EXT}', SOUND, path, modsAllowed);

		mutex.acquire();
		var alreadyCached:Bool = Paths.currentTrackedSounds.exists(file);
		mutex.release();

		//trace('precaching sound: $file');
		if(!alreadyCached)
		{
			var hasSysFile:Bool = #if sys Paths.fastModOrDiskExists(file) #else false #end;
			if (hasSysFile || OpenFlAssets.exists(file, SOUND))
			{
				var sound:Sound = #if sys hasSysFile ? Sound.fromFile(file) : OpenFlAssets.getSound(file, false) #else OpenFlAssets.getSound(file, false) #end;
				mutex.acquire();
				Paths.currentTrackedSounds.set(file, sound);
				mutex.release();
			}
			else if (beepOnNull)
			{
				trace('SOUND NOT FOUND: $key, PATH: $path');
				FlxG.log.error('SOUND NOT FOUND: $key, PATH: $path');
				return FlxAssets.getSound('flixel/sounds/beep');
			}
		}
		mutex.acquire();
		Paths.localTrackedAssets.push(file);
		mutex.release();

		mutex.acquire();
		var tracked:Sound = Paths.currentTrackedSounds.get(file);
		mutex.release();
		return tracked;
	}

	// thread safe graphic loader
	static function preloadGraphic(key:String):Null<BitmapData>
	{
		try {
			var requestKey:String = 'images/$key';
			#if TRANSLATIONS_ALLOWED requestKey = Language.getFileTranslation(requestKey); #end
			if(requestKey.lastIndexOf('.') < 0) requestKey += '.png';

			mutex.acquire();
			var existingGraphic:FlxGraphic = Paths.currentTrackedAssets.get(requestKey);
			mutex.release();

			if (existingGraphic == null)
			{
				var file:String = Paths.getPath(requestKey, IMAGE);
				var hasSysFile:Bool = #if sys Paths.fastModOrDiskExists(file) #else false #end;
				if (hasSysFile || OpenFlAssets.exists(file, IMAGE))
				{
					#if sys
					var bitmap:BitmapData = hasSysFile ? BitmapData.fromFile(file) : OpenFlAssets.getBitmapData(file, false);
					#else
					var bitmap:BitmapData = OpenFlAssets.getBitmapData(file, false);
					#end

					mutex.acquire();
					requestedBitmaps.set(file, bitmap);
					originalBitmapKeys.set(file, requestKey);
					mutex.release();
					return bitmap;
				}
				else trace('no such image $key exists');
			}
			else
			{
				mutex.acquire();
				if (!Paths.localTrackedAssets.contains(requestKey))
					Paths.localTrackedAssets.push(requestKey);
				mutex.release();
				return existingGraphic.bitmap;
			}
		}
		catch(e:haxe.Exception)
		{
			trace('ERROR! fail on preloading image $key');
		}

		return null;
	}
}
