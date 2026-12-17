package states;

import backend.WeekData;
import backend.Highscore;
import backend.Song;

import objects.HealthIcon;
import objects.MusicPlayer;

import options.GameplayChangersSubstate;
import substates.ResetScoreSubState;

import flixel.math.FlxMath;
import flixel.util.FlxDestroyUtil;

import openfl.utils.Assets;
#if (winrt && target.threaded)
import openfl.display.BitmapData;
import flixel.graphics.FlxGraphic;
import sys.thread.Mutex;
import sys.thread.Thread;
#end

import haxe.Json;

class FreeplayState extends MusicBeatState
{
	var songs:Array<SongMetadata> = [];

	var selector:FlxText;
	private static var curSelected:Int = 0;
	var lerpSelected:Float = 0;
	var curDifficulty:Int = -1;
	private static var lastDifficultyName:String = Difficulty.getDefault();

	var scoreBG:FlxSprite;
	var scoreText:FlxText;
	var diffText:FlxText;
	var lerpScore:Int = 0;
	var lerpRating:Float = 0;
	var intendedScore:Int = 0;
	var intendedRating:Float = 0;

	private var grpSongs:FlxTypedGroup<Alphabet>;
	private var iconGroup:FlxTypedGroup<HealthIcon>;
	private var songTextSlots:Array<Alphabet> = [];
	private var curPlaying:Bool = false;

	private var iconArray:Array<HealthIcon> = [];

	var bg:FlxSprite;
	var intendedColor:Int;

	var missingTextBG:FlxSprite;
	var missingText:FlxText;

	var bottomString:String;
	var bottomText:FlxText;
	var bottomBG:FlxSprite;

	var player:MusicPlayer;

	#if (winrt && target.threaded)
	private static var _iconMutex:Mutex = new Mutex();
	private static var _iconGen:Int = 0;
	private static var _iconPendingQueue:Array<{idx:Int, requestKey:String, file:String, gen:Int}> = [];
	private static var _iconReadyQueue:Array<{idx:Int, requestKey:String, bitmap:BitmapData, gen:Int}> = [];
	private static var _iconWorkerRunning:Bool = false;
	private var _enqueuedIconKeys:Map<String, Bool> = new Map();
	private var _enqueuedIconIdx:Map<Int, Bool> = new Map();
	private var _instanceIconGen:Int = 0;
	private var _lookaheadQueued:Bool = false;

	private static function clearIconAsyncQueues():Void
	{
		_iconMutex.acquire();
		_iconGen++;
		_iconPendingQueue = [];
		var leftover:Array<{idx:Int, requestKey:String, bitmap:BitmapData, gen:Int}> = _iconReadyQueue;
		_iconReadyQueue = [];
		_iconMutex.release();
		for (item in leftover)
		{
			if (item != null && item.bitmap != null)
			{
				try { item.bitmap.dispose(); } catch (_:Dynamic) {}
			}
		}
	}

	private function resolveIconAssetInfo(char:String, modDir:String):{requestKey:String, file:String, isSysFile:Bool}
	{
		var prevMod:String = Mods.currentModDirectory;
		Mods.currentModDirectory = (modDir != null) ? modDir : '';
		var name:String = 'icons/' + char;
		if (!Paths.fileExists('images/' + name + '.png', IMAGE)) name = 'icons/icon-' + char;
		if (!Paths.fileExists('images/' + name + '.png', IMAGE)) name = 'icons/icon-face';
		var requestKey:String = Language.getFileTranslation('images/$name') + '.png';
		var file:String = Paths.getPath(requestKey, IMAGE, null, true);
		var isSysFile:Bool = Paths.fastModOrDiskExists(file);
		Mods.currentModDirectory = prevMod;
		return {requestKey: requestKey, file: file, isSysFile: isSysFile};
	}

	private function enqueueIconDecode(idx:Int, char:String, modDir:String):Bool
	{
		if (char == null || _enqueuedIconIdx.exists(idx))
			return false;
		var info = resolveIconAssetInfo(char, modDir);
		if (Paths.currentTrackedAssets.exists(info.requestKey))
			return true;
		_enqueuedIconIdx.set(idx, true);
		if (!info.isSysFile || _enqueuedIconKeys.exists(info.requestKey))
			return false;
		_enqueuedIconKeys.set(info.requestKey, true);

		var startWorker:Bool = false;
		_iconMutex.acquire();
		_iconPendingQueue.push({idx: idx, requestKey: info.requestKey, file: info.file, gen: _instanceIconGen});
		if (!_iconWorkerRunning)
		{
			_iconWorkerRunning = true;
			startWorker = true;
		}
		_iconMutex.release();

		if (startWorker)
		{
			Thread.create(function()
			{
				while (true)
				{
					_iconMutex.acquire();
					if (_iconPendingQueue.length == 0)
					{
						_iconWorkerRunning = false;
						_iconMutex.release();
						break;
					}
					var job = _iconPendingQueue.shift();
					var curGen:Int = _iconGen;
					_iconMutex.release();

					if (job == null || job.gen != curGen)
						continue;

					var bmp:BitmapData = null;
					try
					{
						bmp = BitmapData.fromFile(job.file);
					}
					catch (_:Dynamic)
					{
						bmp = null;
					}

					_iconMutex.acquire();
					if (job.gen == _iconGen)
					{
						_iconReadyQueue.push({idx: job.idx, requestKey: job.requestKey, bitmap: bmp, gen: job.gen});
					}
					else if (bmp != null)
					{
						_iconMutex.release();
						try { bmp.dispose(); } catch (_:Dynamic) {}
						continue;
					}
					_iconMutex.release();
				}
			});
		}
		return false;
	}

	private function drainReadyAsyncIcons(minVis:Int, maxVis:Int, maxPerFrame:Int = 6):Void
	{
		var drained:Int = 0;
		while (drained < maxPerFrame)
		{
			_iconMutex.acquire();
			var item = (_iconReadyQueue.length > 0) ? _iconReadyQueue.shift() : null;
			var curGen:Int = _iconGen;
			_iconMutex.release();
			if (item == null)
				break;

			if (item.gen != curGen)
			{
				if (item.bitmap != null)
					try { item.bitmap.dispose(); } catch (_:Dynamic) {}
				continue;
			}

			if (item.bitmap != null)
			{
				if (!Paths.currentTrackedAssets.exists(item.requestKey))
					Paths.cacheBitmap(item.requestKey, null, item.bitmap, true);
				else
					try { item.bitmap.dispose(); } catch (_:Dynamic) {}
			}

			if (item.idx >= 0 && item.idx < iconArray.length && iconArray[item.idx] != null)
			{
				var icon:HealthIcon = iconArray[item.idx];
				if (icon.pendingChar != null)
					icon.ensureLoaded();
				var visibleNow:Bool = (item.idx >= minVis && item.idx < maxVis);
				icon.visible = icon.active = visibleNow;
			}
			drained++;
		}
	}
	#end

	private var _alphabetBatchIdx:Int = 0;

	override function create()
	{
		#if winrt
		StorageUtil.ensureUSBModsReadyBlocking();
		StorageUtil.triggerUSBKeepAlivePulse();
		#if target.threaded
		clearIconAsyncQueues();
		_instanceIconGen = _iconGen;
		#end
		#end
		_alphabetBatchIdx = 0;
		Paths.clearStoredMemory();
		
		persistentUpdate = persistentDraw = true;
		if (FlxG.camera != null)
			FlxG.camera.visible = true;
		PlayState.isStoryMode = false;
		WeekData.reloadWeekFiles(false);

		#if DISCORD_ALLOWED
		// Updating Discord Rich Presence
		DiscordClient.changePresence("In the Menus", null);
		#end

		final accept:String = "ACCEPT";
		final reject:String = "BACK";

		if(WeekData.weeksList.length < 1)
		{
			FlxTransitionableState.skipNextTransIn = true;
			persistentUpdate = false;
			MusicBeatState.switchState(new states.ErrorState("NO WEEKS ADDED FOR FREEPLAY\n\nPress " + accept + " to go to the Week Editor Menu.\nPress " + reject + " to return to Main Menu.",
				function() MusicBeatState.switchState(new states.editors.WeekEditorState()),
				function() MusicBeatState.switchState(new states.MainMenuState())));
			return;
		}

		for (i in 0...WeekData.weeksList.length)
		{
			if(weekIsLocked(WeekData.weeksList[i])) continue;

			var leWeek:WeekData = WeekData.weeksLoaded.get(WeekData.weeksList[i]);
			var leSongs:Array<String> = [];
			var leChars:Array<String> = [];

			for (j in 0...leWeek.songs.length)
			{
				leSongs.push(leWeek.songs[j][0]);
				leChars.push(leWeek.songs[j][1]);
			}

			WeekData.setDirectoryFromWeek(leWeek);
			for (song in leWeek.songs)
			{
				var colors:Array<Int> = song[2];
				if(colors == null || colors.length < 3)
				{
					colors = [146, 113, 253];
				}
				addSong(song[0], i, song[1], FlxColor.fromRGB(colors[0], colors[1], colors[2]));
			}
		}
		Mods.loadTopMod();

		bg = new FlxSprite().loadGraphic(Paths.image('menuDesat'));
		bg.antialiasing = ClientPrefs.data.antialiasing;
		add(bg);
		bg.screenCenter();

		grpSongs = new FlxTypedGroup<Alphabet>();
		add(grpSongs);

		iconGroup = new FlxTypedGroup<HealthIcon>();
		add(iconGroup);

		for (_ in 0...songs.length)
		{
			songTextSlots.push(null);
			iconArray.push(null);
		}

		scoreText = new FlxText(FlxG.width * 0.7, 5, 0, "", 32);
		scoreText.setFormat(Paths.font("vcr.ttf"), 32, FlxColor.WHITE, RIGHT);

		scoreBG = new FlxSprite(scoreText.x - 6, 0).makeGraphic(1, 66, 0xFF000000);
		scoreBG.alpha = 0.6;
		add(scoreBG);

		diffText = new FlxText(scoreText.x, scoreText.y + 36, 0, "", 24);
		diffText.font = scoreText.font;
		add(diffText);

		add(scoreText);


		missingTextBG = new FlxSprite().makeGraphic(FlxG.width, FlxG.height, FlxColor.BLACK);
		missingTextBG.alpha = 0.6;
		missingTextBG.visible = false;
		add(missingTextBG);
		
		missingText = new FlxText(50, 0, FlxG.width - 100, '', 24);
		missingText.setFormat(Paths.font("vcr.ttf"), 24, FlxColor.WHITE, CENTER, FlxTextBorderStyle.OUTLINE, FlxColor.BLACK);
		missingText.scrollFactor.set();
		missingText.visible = false;
		add(missingText);

		if(curSelected >= songs.length) curSelected = 0;
		if(songs.length > 0)
		{
			bg.color = songs[curSelected].color;
			intendedColor = bg.color;
		}
		lerpSelected = curSelected;

		curDifficulty = Math.round(Math.max(0, Difficulty.defaultList.indexOf(lastDifficultyName)));

		bottomBG = new FlxSprite(0, FlxG.height - 26).makeGraphic(FlxG.width, 26, 0xFF000000);
		bottomBG.alpha = 0.6;
		add(bottomBG);

		final space:String = (controls.controllerMode) ? "X" : "SPACE";
		final control:String = (controls.controllerMode) ? "Y" : "CTRL";
		final reset:String = (controls.controllerMode) ? "VIEW" : "RESET";
		
		var leText:String = Language.getPhrase("freeplay_tip", "Press {1} to listen to the Song / Press {2} to open the Gameplay Changers Menu / Press {3} to Reset your Score and Accuracy.", [space, control, reset]);
		bottomString = leText;
		var size:Int = 16;
		bottomText = new FlxText(bottomBG.x, bottomBG.y + 4, FlxG.width, leText, size);
		bottomText.setFormat(Paths.font("vcr.ttf"), size, FlxColor.WHITE, CENTER);
		bottomText.scrollFactor.set();
		add(bottomText);
		
		player = new MusicPlayer(this);
		add(player);
		
		if (songs.length > 0)
		{
			changeSelection();
			updateTexts();
		}

		super.create();
		Paths.clearUnusedMemory(false);
	}

	override function closeSubState()
	{
		changeSelection(0, false);
		persistentUpdate = true;
		super.closeSubState();
	}

	public function addSong(songName:String, weekNum:Int, songCharacter:String, color:Int)
	{
		songs.push(new SongMetadata(songName, weekNum, songCharacter, color));
	}

	function weekIsLocked(name:String):Bool
	{
		var leWeek:WeekData = WeekData.weeksLoaded.get(name);
		return (!leWeek.startUnlocked && leWeek.weekBefore.length > 0 && (!StoryMenuState.weekCompleted.exists(leWeek.weekBefore) || !StoryMenuState.weekCompleted.get(leWeek.weekBefore)));
	}

	var instPlaying:Int = -1;
	public static var vocals:FlxSound = null;
	public static var opponentVocals:FlxSound = null;
	var holdTime:Float = 0;
	var _lastScoreDisplay:String = '';

	var stopMusicPlay:Bool = false;
	override function update(elapsed:Float)
	{
		if(WeekData.weeksList.length < 1)
			return;

		if (FlxG.sound.music.volume < 0.7)
			FlxG.sound.music.volume += 0.5 * elapsed;

		lerpScore = Math.floor(FlxMath.lerp(intendedScore, lerpScore, Math.exp(-elapsed * 24)));
		lerpRating = FlxMath.lerp(intendedRating, lerpRating, Math.exp(-elapsed * 12));

		if (Math.abs(lerpScore - intendedScore) <= 10)
			lerpScore = intendedScore;
		if (Math.abs(lerpRating - intendedRating) <= 0.01)
			lerpRating = intendedRating;

		var ratingSplit:Array<String> = Std.string(CoolUtil.floorDecimal(lerpRating * 100, 2)).split('.');
		if(ratingSplit.length < 2) //No decimals, add an empty space
			ratingSplit.push('');
		
		while(ratingSplit[1].length < 2) //Less than 2 decimals in it, add decimals then
			ratingSplit[1] += '0';

		var shiftMult:Int = 1;
		if((FlxG.keys.pressed.SHIFT || FlxG.gamepads.anyPressed(LEFT_SHOULDER) || FlxG.gamepads.anyPressed(RIGHT_SHOULDER)) && !player.playingMusic) shiftMult = 3;

		if (!player.playingMusic)
		{
			final newScoreStr:String = Language.getPhrase('personal_best', 'PERSONAL BEST: {1} ({2}%)', [lerpScore, ratingSplit.join('.')]);
			if (newScoreStr != _lastScoreDisplay)
			{
				_lastScoreDisplay = newScoreStr;
				scoreText.text = newScoreStr;
				positionHighscore();
			}
			
			if(songs.length > 1)
			{
				if(FlxG.keys.justPressed.HOME)
				{
					curSelected = 0;
					changeSelection();
					holdTime = 0;	
				}
				else if(FlxG.keys.justPressed.END)
				{
					curSelected = songs.length - 1;
					changeSelection();
					holdTime = 0;	
				}
				if (controls.UI_UP_P)
				{
					changeSelection(-shiftMult);
					holdTime = 0;
				}
				if (controls.UI_DOWN_P)
				{
					changeSelection(shiftMult);
					holdTime = 0;
				}

				if(controls.UI_DOWN || controls.UI_UP)
				{
					var checkLastHold:Int = Math.floor((holdTime - 0.5) * 10);
					holdTime += elapsed;
					var checkNewHold:Int = Math.floor((holdTime - 0.5) * 10);

					if(holdTime > 0.5 && checkNewHold - checkLastHold > 0)
						changeSelection((checkNewHold - checkLastHold) * (controls.UI_UP ? -shiftMult : shiftMult));
				}

				if(FlxG.mouse.wheel != 0)
				{
					FlxG.sound.play(Paths.sound('scrollMenu'), 0.2);
					changeSelection(-shiftMult * FlxG.mouse.wheel, false);
				}
			}

			if (controls.UI_LEFT_P)
			{
				changeDiff(-1);
				_updateSongLastDifficulty();
			}
			else if (controls.UI_RIGHT_P)
			{
				changeDiff(1);
				_updateSongLastDifficulty();
			}
		}

		if (controls.BACK)
		{
			if (player.playingMusic)
			{
				FlxG.sound.music.stop();
				destroyFreeplayVocals();
				FlxG.sound.music.volume = 0;
				instPlaying = -1;

				player.playingMusic = false;
				player.switchPlayMusic();

				FlxG.sound.playMusic(Paths.music('freakyMenu'), 0);
				FlxTween.tween(FlxG.sound.music, {volume: 1}, 1);
			}
			else 
			{
				persistentUpdate = false;
				FlxG.sound.play(Paths.sound('cancelMenu'));
				MusicBeatState.switchState(new MainMenuState());
			}
		}

		if((FlxG.keys.justPressed.CONTROL || FlxG.gamepads.anyJustPressed(Y)) && !player.playingMusic)
		{
			persistentUpdate = false;
			openSubState(new GameplayChangersSubstate());
		}
		else if(FlxG.keys.justPressed.SPACE || FlxG.gamepads.anyJustPressed(X))
		{
			if(instPlaying != curSelected && !player.playingMusic)
			{
				destroyFreeplayVocals();
				FlxG.sound.music.volume = 0;

				Mods.currentModDirectory = songs[curSelected].folder;
				var poop:String = Highscore.formatSong(songs[curSelected].songName.toLowerCase(), curDifficulty);
				Song.loadFromJson(poop, songs[curSelected].songName.toLowerCase());
				#if winrt
				StorageUtil.ensureSongAudioSyncedBlocking(Mods.currentModDirectory, [songs[curSelected].songName, PlayState.SONG != null ? PlayState.SONG.song : '']);
				#end
				if (PlayState.SONG.needsVoices)
				{
					vocals = new FlxSound();
					try
					{
						var playerVocals:String = getVocalFromCharacter(PlayState.SONG.player1);
						var loadedVocals = Paths.voices(PlayState.SONG.song, (playerVocals != null && playerVocals.length > 0) ? playerVocals : 'Player');
						if(loadedVocals == null) loadedVocals = Paths.voices(PlayState.SONG.song);
						
						if(loadedVocals != null && loadedVocals.length > 0)
						{
							vocals.loadEmbedded(loadedVocals);
							FlxG.sound.list.add(vocals);
							vocals.persist = vocals.looped = true;
							vocals.volume = 0.8;
							vocals.play();
							vocals.pause();
						}
						else vocals = FlxDestroyUtil.destroy(vocals);
					}
					catch(e:Dynamic)
					{
						vocals = FlxDestroyUtil.destroy(vocals);
					}
					
					opponentVocals = new FlxSound();
					try
					{
						//trace('please work...');
						var oppVocals:String = getVocalFromCharacter(PlayState.SONG.player2);
						var loadedVocals = Paths.voices(PlayState.SONG.song, (oppVocals != null && oppVocals.length > 0) ? oppVocals : 'Opponent');
						
						if(loadedVocals != null && loadedVocals.length > 0)
						{
							opponentVocals.loadEmbedded(loadedVocals);
							FlxG.sound.list.add(opponentVocals);
							opponentVocals.persist = opponentVocals.looped = true;
							opponentVocals.volume = 0.8;
							opponentVocals.play();
							opponentVocals.pause();
							//trace('yaaay!!');
						}
						else opponentVocals = FlxDestroyUtil.destroy(opponentVocals);
					}
					catch(e:Dynamic)
					{
						//trace('FUUUCK');
						opponentVocals = FlxDestroyUtil.destroy(opponentVocals);
					}
				}

				FlxG.sound.playMusic(Paths.inst(PlayState.SONG.song), 0.8);
				FlxG.sound.music.pause();
				instPlaying = curSelected;

				player.playingMusic = true;
				player.curTime = 0;
				player.switchPlayMusic();
				player.pauseOrResume(true);
			}
			else if (instPlaying == curSelected && player.playingMusic)
			{
				player.pauseOrResume(!player.playing);
			}
		}
		else if (controls.ACCEPT && !player.playingMusic)
		{
			persistentUpdate = false;
			var songLowercase:String = Paths.formatToSongPath(songs[curSelected].songName);
			var poop:String = Highscore.formatSong(songLowercase, curDifficulty);

			try
			{
				Song.loadFromJson(poop, songLowercase);
				PlayState.isStoryMode = false;
				PlayState.storyDifficulty = curDifficulty;

				trace('CURRENT WEEK: ' + WeekData.getWeekFileName());
			}
			catch(e:haxe.Exception)
			{
				trace('ERROR! ${e.message}');

				var errorStr:String = e.message;
				if(errorStr.contains('There is no TEXT asset with an ID of')) errorStr = 'Missing file: ' + errorStr.substring(errorStr.indexOf(songLowercase), errorStr.length-1); //Missing chart
				else errorStr += '\n\n' + e.stack;

				missingText.text = 'ERROR WHILE LOADING CHART:\n$errorStr';
				missingText.screenCenter(Y);
				missingText.visible = true;
				missingTextBG.visible = true;
				FlxG.sound.play(Paths.sound('cancelMenu'));

				updateTexts(elapsed);
				super.update(elapsed);
				return;
			}

			LoadingState.prepareToSong();
			LoadingState.loadAndSwitchState(new PlayState());
			#if !SHOW_LOADING_SCREEN FlxG.sound.music.stop(); #end
			stopMusicPlay = true;

			destroyFreeplayVocals();
			#if (MODS_ALLOWED && DISCORD_ALLOWED)
			DiscordClient.loadModRPC();
			#end
		}
		else if(controls.RESET && !player.playingMusic)
		{
			persistentUpdate = false;
			openSubState(new ResetScoreSubState(songs[curSelected].songName, curDifficulty, songs[curSelected].songCharacter));
			FlxG.sound.play(Paths.sound('scrollMenu'));
		}

		batchCreateAlphabets(5);
		updateTexts(elapsed);
		super.update(elapsed);
	}

	private function batchCreateAlphabets(maxPerFrame:Int = 5):Void
	{
		if (songs == null || songs.length == 0)
			return;

		var created:Int = 0;
		var winMin:Int = Std.int(Math.max(0, curSelected - 10));
		var winMax:Int = Std.int(Math.min(songs.length, curSelected + 11));
		for (i in winMin...winMax)
		{
			if (songTextSlots[i] == null)
			{
				ensureSongRowCreated(i);
				created++;
				if (created >= maxPerFrame)
					return;
			}
		}

		while (_alphabetBatchIdx < songs.length)
		{
			var idx:Int = _alphabetBatchIdx++;
			if (songTextSlots[idx] == null)
			{
				ensureSongRowCreated(idx);
				created++;
				if (created >= maxPerFrame)
					return;
			}
		}
	}
	
	function getVocalFromCharacter(char:String)
	{
		try
		{
			var path:String = Paths.getPath('characters/$char.json', TEXT);
			#if MODS_ALLOWED
			var character:Dynamic = Json.parse(Paths.fastModOrDiskExists(path) ? Paths.getCachedText(path) : Assets.getText(path));
			#else
			var character:Dynamic = Json.parse(Assets.getText(path));
			#end
			return character.vocals_file;
		}
		catch (e:Dynamic) {}
		return null;
	}

	public static function destroyFreeplayVocals() {
		if(vocals != null) vocals.stop();
		vocals = FlxDestroyUtil.destroy(vocals);

		if(opponentVocals != null) opponentVocals.stop();
		opponentVocals = FlxDestroyUtil.destroy(opponentVocals);
	}

	function changeDiff(change:Int = 0)
	{
		if (player.playingMusic)
			return;

		curDifficulty = FlxMath.wrap(curDifficulty + change, 0, Difficulty.list.length-1);
		#if !switch
		intendedScore = Highscore.getScore(songs[curSelected].songName, curDifficulty);
		intendedRating = Highscore.getRating(songs[curSelected].songName, curDifficulty);
		#end

		lastDifficultyName = Difficulty.getString(curDifficulty, false);
		var displayDiff:String = Difficulty.getString(curDifficulty);
		if (Difficulty.list.length > 1)
			diffText.text = '< ' + displayDiff.toUpperCase() + ' >';
		else
			diffText.text = displayDiff.toUpperCase();

		positionHighscore();
		missingText.visible = false;
		missingTextBG.visible = false;
	}

	function changeSelection(change:Int = 0, playSound:Bool = true)
	{
		if (player.playingMusic)
			return;

		curSelected = FlxMath.wrap(curSelected + change, 0, songs.length-1);
		_updateSongLastDifficulty();
		if(playSound) FlxG.sound.play(Paths.sound('scrollMenu'), 0.4);

		var newColor:Int = songs[curSelected].color;
		if(newColor != intendedColor)
		{
			intendedColor = newColor;
			FlxTween.cancelTweensOf(bg);
			FlxTween.color(bg, 1, bg.color, intendedColor);
		}

		for (i in _lastVisibles)
		{
			var item:Alphabet = (i >= 0 && i < songTextSlots.length) ? songTextSlots[i] : null;
			var icon:HealthIcon = (i >= 0 && i < iconArray.length) ? iconArray[i] : null;
			if (item != null) item.alpha = (i == curSelected) ? 1 : 0.6;
			if (icon != null) icon.alpha = (i == curSelected) ? 1 : 0.6;
		}
		if (curSelected >= 0 && curSelected < songTextSlots.length)
		{
			if (songTextSlots[curSelected] != null) songTextSlots[curSelected].alpha = 1;
			if (iconArray[curSelected] != null) iconArray[curSelected].alpha = 1;
		}
		
		Mods.currentModDirectory = songs[curSelected].folder;
		PlayState.storyWeek = songs[curSelected].week;
		Difficulty.loadFromWeek();
		
		var savedDiff:String = songs[curSelected].lastDifficulty;
		var lastDiff:Int = Difficulty.list.indexOf(lastDifficultyName);
		if(savedDiff != null && !Difficulty.list.contains(savedDiff) && Difficulty.list.contains(savedDiff))
			curDifficulty = Math.round(Math.max(0, Difficulty.list.indexOf(savedDiff)));
		else if(lastDiff > -1)
			curDifficulty = lastDiff;
		else if(Difficulty.list.contains(Difficulty.getDefault()))
			curDifficulty = Math.round(Math.max(0, Difficulty.defaultList.indexOf(Difficulty.getDefault())));
		else
			curDifficulty = 0;

		changeDiff();
		_updateSongLastDifficulty();
	}

	inline private function _updateSongLastDifficulty()
		songs[curSelected].lastDifficulty = Difficulty.getString(curDifficulty, false);

	private function positionHighscore()
	{
		scoreText.x = FlxG.width - scoreText.width - 6;
		scoreBG.scale.x = FlxG.width - scoreText.x + 6;
		scoreBG.x = FlxG.width - (scoreBG.scale.x / 2);
		diffText.x = Std.int(scoreBG.x + (scoreBG.width / 2));
		diffText.x -= diffText.width / 2;
	}

	private function ensureSongRowCreated(i:Int):Alphabet
	{
		var songText:Alphabet = songTextSlots[i];
		if (songText != null)
			return songText;

		songText = new Alphabet(90, 320, songs[i].songName, true);
		songText.targetY = i;
		songText.isMenuItem = false;
		songText.scaleX = Math.min(1, 980 / songText.width);
		songText.snapToPosition();
		songText.alpha = (i == curSelected) ? 1 : 0.6;
		songText.visible = songText.active = false;
		grpSongs.add(songText);
		songTextSlots[i] = songText;

		var icon:HealthIcon = new HealthIcon(songs[i].songCharacter, false, true, true);
		icon.pendingModDir = songs[i].folder;
		icon.sprTracker = songText;
		icon.alpha = songText.alpha;
		icon.visible = icon.active = false;
		icon.setPosition(songText.x + songText.width + 12, songText.y - 30);
		iconArray[i] = icon;
		iconGroup.add(icon);

		return songText;
	}

	var _drawDistance:Int = 4;
	var _lastVisibles:Array<Int> = [];
	public function updateTexts(elapsed:Float = 0.0)
	{
		lerpSelected = FlxMath.lerp(curSelected, lerpSelected, Math.exp(-elapsed * 9.6));
		for (i in _lastVisibles)
		{
			var prevItem:Alphabet = (i >= 0 && i < songTextSlots.length) ? songTextSlots[i] : null;
			var prevIcon:HealthIcon = (i >= 0 && i < iconArray.length) ? iconArray[i] : null;
			if (prevItem != null) prevItem.visible = prevItem.active = false;
			if (prevIcon != null) prevIcon.visible = prevIcon.active = false;
		}
		_lastVisibles = [];

		var min:Int = Math.round(Math.max(0, Math.min(songs.length, lerpSelected - _drawDistance)));
		var max:Int = Math.round(Math.max(0, Math.min(songs.length, lerpSelected + _drawDistance)));
		#if (winrt && target.threaded)
		drainReadyAsyncIcons(min, max, (elapsed == 0.0) ? 2 : 6);
		#end
		var pendingIcons:Array<Int> = [];
		for (i in min...max)
		{
			var item:Alphabet = ensureSongRowCreated(i);
			item.visible = item.active = true;
			item.x = ((item.targetY - lerpSelected) * item.distancePerItem.x) + item.startPosition.x;
			item.y = ((item.targetY - lerpSelected) * 1.3 * item.distancePerItem.y) + item.startPosition.y;
			item.alpha = (i == curSelected) ? 1 : 0.6;

			var icon:HealthIcon = iconArray[i];
			icon.alpha = item.alpha;
			icon.setPosition(item.x + item.width + 12, item.y - 30);
			if (icon.pendingChar != null)
			{
				icon.visible = icon.active = false;
				pendingIcons.push(i);
			}
			else
			{
				icon.visible = icon.active = true;
			}
			_lastVisibles.push(i);
		}

		if (pendingIcons.length > 0)
		{
			if (pendingIcons.length > 1)
				pendingIcons.sort((a, b) -> Std.int(Math.abs(a - curSelected) - Math.abs(b - curSelected)));

			#if (winrt && target.threaded)
			for (idx in pendingIcons)
			{
				var icon:HealthIcon = iconArray[idx];
				var info = resolveIconAssetInfo(songs[idx].songCharacter, songs[idx].folder);
				if (Paths.currentTrackedAssets.exists(info.requestKey) || !info.isSysFile || (elapsed == 0.0 && idx == curSelected))
				{
					icon.ensureLoaded();
					icon.visible = icon.active = true;
				}
				else
				{
					enqueueIconDecode(idx, songs[idx].songCharacter, songs[idx].folder);
				}
			}
			#else
			if (elapsed == 0.0)
			{
				for (idx in pendingIcons)
				{
					var icon:HealthIcon = iconArray[idx];
					icon.ensureLoaded();
					icon.visible = icon.active = true;
				}
			}
			else
			{
				var loadStart:Float = haxe.Timer.stamp();
				var loadedCount:Int = 0;
				for (idx in pendingIcons)
				{
					if (loadedCount > 0 && (loadedCount >= 6 || (haxe.Timer.stamp() - loadStart) >= 0.004))
						break;
					var icon:HealthIcon = iconArray[idx];
					icon.ensureLoaded();
					icon.visible = icon.active = true;
					loadedCount++;
				}
			}
			#end
		}

		#if (winrt && target.threaded)
		if (!_lookaheadQueued && songs.length > 0)
		{
			_lookaheadQueued = true;
			var lookMin:Int = Std.int(Math.max(0, curSelected - 10));
			var lookMax:Int = Std.int(Math.min(songs.length, curSelected + 11));
			for (li in lookMin...lookMax)
			{
				if (li < min || li >= max)
					enqueueIconDecode(li, songs[li].songCharacter, songs[li].folder);
			}
		}
		#end
	}

	override function destroy():Void
	{
		#if (winrt && target.threaded)
		clearIconAsyncQueues();
		#end
		super.destroy();

		FlxG.autoPause = ClientPrefs.data.autoPause;
		if (!FlxG.sound.music.playing && !stopMusicPlay)
			FlxG.sound.playMusic(Paths.music('freakyMenu'));
	}	
}

class SongMetadata
{
	public var songName:String = "";
	public var week:Int = 0;
	public var songCharacter:String = "";
	public var color:Int = -7179779;
	public var folder:String = "";
	public var lastDifficulty:String = null;

	public function new(song:String, week:Int, songCharacter:String, color:Int)
	{
		this.songName = song;
		this.week = week;
		this.songCharacter = songCharacter;
		this.color = color;
		this.folder = Mods.currentModDirectory;
		if(this.folder == null) this.folder = '';
	}
}
