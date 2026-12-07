package backend;

#if (winrt && MODS_ALLOWED)
import haxe.Json;
import backend.Song;
import backend.StageData;
import objects.Note;
import objects.NoteSplash;
import sys.io.File;
import sys.FileSystem;

using StringTools;

class SongAssetResolver
{
	public static function buildSongAssetTargets():Array<String>
	{
		var out:Array<String> = [];
		var seen:Map<String, Bool> = new Map();

		inline function addTarget(kind:String, rawRel:String):Void
		{
			if (rawRel == null) return;
			var clean:String = rawRel.trim().replace('\\', '/');
			while (clean.startsWith('/')) clean = clean.substr(1);
			while (clean.contains('//')) clean = clean.replace('//', '/');
			if (clean.length == 0 || clean.contains('..') || clean.contains(':') || clean.contains('\n') || clean.contains('\r'))
				return;

			var entry:String = kind + '|' + clean;
			var keyLower:String = entry.toLowerCase();
			if (!seen.exists(keyLower))
			{
				seen.set(keyLower, true);
				out.push(entry);
			}
		}

		inline function stripKnownExt(p:String, exts:Array<String>):String
		{
			var lower:String = p.toLowerCase();
			for (ext in exts)
			{
				if (lower.endsWith(ext))
					return p.substr(0, p.length - ext.length);
			}
			return p;
		}

		inline function addImageKey(imgKey:String):Void
		{
			if (imgKey == null) return;
			for (part in imgKey.split(','))
			{
				var k:String = part.trim().replace('\\', '/');
				while (k.startsWith('/')) k = k.substr(1);
				if (k.toLowerCase().startsWith('images/'))
					k = k.substr('images/'.length);
				if (k.length == 0) continue;
				if (k.endsWith('/'))
				{
					var dirClean:String = k.substr(0, k.length - 1);
					if (dirClean.length > 0)
						addTarget('D', 'images/' + dirClean);
				}
				else
				{
					k = stripKnownExt(k, ['.png', '.xml', '.json', '.txt']);
					if (k.length > 0)
						addTarget('S', 'images/' + k);
				}
			}
		}

		inline function addSoundKey(sndKey:String):Void
		{
			if (sndKey == null) return;
			var k:String = sndKey.trim().replace('\\', '/');
			while (k.startsWith('/')) k = k.substr(1);
			if (k.toLowerCase().startsWith('sounds/'))
				k = k.substr('sounds/'.length);
			k = stripKnownExt(k, ['.ogg', '.wav', '.mp3']);
			if (k.length > 0)
				addTarget('S', 'sounds/' + k);
		}

		inline function addMusicKey(musKey:String):Void
		{
			if (musKey == null) return;
			var k:String = musKey.trim().replace('\\', '/');
			while (k.startsWith('/')) k = k.substr(1);
			if (k.toLowerCase().startsWith('music/'))
				k = k.substr('music/'.length);
			k = stripKnownExt(k, ['.ogg', '.wav', '.mp3']);
			if (k.length > 0)
				addTarget('S', 'music/' + k);
		}

		inline function addVideoKey(vidKey:String):Void
		{
			if (vidKey == null) return;
			var k:String = vidKey.trim().replace('\\', '/');
			while (k.startsWith('/')) k = k.substr(1);
			if (k.toLowerCase().startsWith('videos/'))
				k = k.substr('videos/'.length);
			if (k.toLowerCase().startsWith('assets/videos/'))
				k = k.substr('assets/videos/'.length);
			if (k.toLowerCase().startsWith('mods/'))
			{
				var vIdx:Int = k.toLowerCase().indexOf('/videos/');
				if (vIdx >= 0) k = k.substr(vIdx + '/videos/'.length);
			}
			k = stripKnownExt(k, ['.mp4', '.mov', '.mkv', '.webm', '.avi']);
			if (k.length > 0)
				addTarget('S', 'videos/' + k);
		}

		inline function addAmbiguousCandidate(raw:String):Void
		{
			if (raw == null) return;
			var s:String = raw.trim().replace('\\', '/');
			while (s.startsWith('./')) s = s.substr(2);
			while (s.startsWith('/')) s = s.substr(1);
			if (s.length == 0 || s.length > 110) return;
			if (s.contains(' ') && !s.contains('/') && !s.contains('_') && !s.contains('-'))
			{
				// Allow 1-2 short words like custom stage/video names, skip long sentences/dialogue text
				if (s.split(' ').length > 3) return;
			}
			for (i in 0...s.length)
			{
				var c:Int = s.charCodeAt(i);
				if (c < 32 || c == '<'.code || c == '>'.code || c == '|'.code || c == '?'.code || c == '*'.code || c == '"'.code || c == ';'.code || c == '='.code)
					return;
			}

			var lower:String = s.toLowerCase();
			if (lower.startsWith('images/'))
				addImageKey(s.substr('images/'.length));
			else if (lower.startsWith('sounds/'))
				addSoundKey(s.substr('sounds/'.length));
			else if (lower.startsWith('music/'))
				addMusicKey(s.substr('music/'.length));
			else if (lower.startsWith('videos/'))
				addVideoKey(s.substr('videos/'.length));
			else if (lower.endsWith('.png') || lower.endsWith('.xml'))
				addImageKey(s);
			else if (lower.endsWith('.mp4') || lower.endsWith('.mov') || lower.endsWith('.webm') || lower.endsWith('.mkv') || lower.endsWith('.avi'))
				addVideoKey(s);
			else if (lower.endsWith('.ogg') || lower.endsWith('.wav'))
			{
				var baseSnd:String = stripKnownExt(s, ['.ogg', '.wav']);
				addSoundKey(baseSnd);
				addMusicKey(baseSnd);
			}
			else
			{
				addTarget('A', s);
			}
		}

		var song:SwagSong = PlayState.SONG;
		if (song == null) return out;

		var folder:String = Paths.formatToSongPath((Song.loadedSongName != null && Song.loadedSongName.length > 0) ? Song.loadedSongName : song.song);

		// 1. Core Note Skins, Splashes, and Standard Gameplay HUD/Countdown/Pause/GameOver overrides
		var noteSkin:String = (song.arrowSkin != null && song.arrowSkin.trim().length > 1) ? song.arrowSkin.trim() : Note.defaultNoteSkin;
		addImageKey(noteSkin);
		addImageKey(noteSkin + Note.getNoteSkinPostfix());
		addImageKey('NOTE_assets');
		addImageKey('HURTNOTE_assets');

		var splashSkin:String = (song.splashSkin != null && song.splashSkin.trim().length > 0) ? song.splashSkin.trim() : NoteSplash.defaultNoteSplash;
		addImageKey(splashSkin);
		addImageKey(splashSkin + NoteSplash.getSplashSkinPostfix());
		addImageKey('noteSplashes');

		for (hudImg in ['healthBar', 'timeBar', 'ready', 'set', 'go', 'sick', 'good', 'bad', 'shit', 'combo', 'alphabet', 'speech_bubble'])
			addImageKey(hudImg);
		addTarget('P', 'images/num');
		addTarget('D', 'images/pauseAlt');
		addTarget('D', 'images/dialogue');

		for (sfx in ['intro3', 'intro2', 'intro1', 'introGo', 'hitsound', 'fnf_loss_sfx', 'scrollMenu', 'confirmMenu', 'cancelMenu', 'dialogue', 'dialogueClose'])
		{
			addSoundKey(sfx);
			addSoundKey(sfx + '-pixel');
		}
		addTarget('P', 'sounds/missnote');

		var pauseSong:String = Paths.formatToSongPath(ClientPrefs.data.pauseMusic);
		if (pauseSong != null && pauseSong.length > 0 && pauseSong != 'none')
			addMusicKey(pauseSong);
		addMusicKey('breakfast');
		addMusicKey('Tea Time');
		addMusicKey('tea-time');
		addMusicKey('gameOver');
		addMusicKey('gameOverEnd');
		addMusicKey('gameOver-pixel');
		addMusicKey('gameOverEnd-pixel');

		// 2. Collect Characters, Stages, Custom Events, and Custom NoteTypes
		var charsToInspect:Array<String> = [];
		var stagesToInspect:Array<String> = [];
		var eventsUsed:Array<String> = [];
		var noteTypesUsed:Array<String> = [];

		inline function addCharName(c:String):Void
		{
			if (c == null) return;
			var ct:String = c.trim();
			if (ct.length > 0 && !charsToInspect.contains(ct))
				charsToInspect.push(ct);
		}
		inline function addStageName(st:String):Void
		{
			if (st == null) return;
			var stt:String = st.trim();
			if (stt.length > 0 && !stagesToInspect.contains(stt))
				stagesToInspect.push(stt);
		}
		inline function addEventName(ev:String):Void
		{
			if (ev == null) return;
			var evt:String = ev.trim();
			if (evt.length > 0 && !eventsUsed.contains(evt))
				eventsUsed.push(evt);
		}
		inline function addNoteTypeName(nt:String):Void
		{
			if (nt == null) return;
			var ntt:String = nt.trim();
			if (ntt.length > 0 && !noteTypesUsed.contains(ntt))
			{
				noteTypesUsed.push(ntt);
				addImageKey(ntt);
				addImageKey('custom_notetypes/' + ntt);
			}
		}

		addCharName(song.player1 != null ? song.player1 : 'bf');
		addCharName(song.player2 != null ? song.player2 : 'dad');
		addCharName((song.gfVersion != null && song.gfVersion.length > 0) ? song.gfVersion : 'gf');
		addCharName('bf-dead');
		if (song.gameOverChar != null && song.gameOverChar.trim().length > 0)
			addCharName(song.gameOverChar);
		if (song.gameOverSound != null && song.gameOverSound.trim().length > 0)
			addSoundKey(song.gameOverSound);
		if (song.gameOverLoop != null && song.gameOverLoop.trim().length > 0)
			addMusicKey(song.gameOverLoop);
		if (song.gameOverEnd != null && song.gameOverEnd.trim().length > 0)
			addMusicKey(song.gameOverEnd);

		var initialStage:String = (song.stage != null && song.stage.length > 0) ? song.stage : StageData.vanillaSongStage(folder);
		addStageName(initialStage);

		// Inspect chart notes for custom noteTypes
		if (song.notes != null)
		{
			for (sec in song.notes)
			{
				if (sec == null || sec.sectionNotes == null) continue;
				for (n in sec.sectionNotes)
				{
					if (n != null && n.length > 3 && n[3] != null && Std.isOfType(n[3], String))
						addNoteTypeName(cast n[3]);
				}
			}
		}

		// Helper to process chart events array (both PlayState.SONG.events and data/<song>/events.json)
		function inspectEventsList(evList:Array<Dynamic>):Void
		{
			if (evList == null) return;
			for (evEntry in evList)
			{
				if (evEntry == null || !Std.isOfType(evEntry, Array)) continue;
				var arr:Array<Dynamic> = cast evEntry;
				if (arr.length < 2 || arr[1] == null || !Std.isOfType(arr[1], Array)) continue;
				var subEvents:Array<Dynamic> = cast arr[1];
				for (se in subEvents)
				{
					if (se == null || !Std.isOfType(se, Array)) continue;
					var sub:Array<Dynamic> = cast se;
					var evName:String = (sub.length > 0 && sub[0] != null) ? Std.string(sub[0]).trim() : '';
					var val1:String = (sub.length > 1 && sub[1] != null) ? Std.string(sub[1]).trim() : '';
					var val2:String = (sub.length > 2 && sub[2] != null) ? Std.string(sub[2]).trim() : '';

					if (evName.length > 0)
						addEventName(evName);

					var evLower:String = evName.toLowerCase();
					if (evLower == 'change character')
						addCharName(val2);
					else if (evLower == 'change stage')
						addStageName(val1.length > 0 ? val1 : val2);
					else
					{
						if (val1.length > 0 && !isPureNumber(val1))
							addAmbiguousCandidate(val1);
						if (val2.length > 0 && !isPureNumber(val2))
							addAmbiguousCandidate(val2);
					}
				}
			}
		}

		if (song.events != null)
			inspectEventsList(cast song.events);

		// Also inspect data/<folder>/events.json, preload.json, and dialogue*.json on SSD
		try
		{
			var eventsJsonPath:String = Paths.json('$folder/events');
			var rawEvText:String = readLocalOrAssetText(eventsJsonPath);
			if (rawEvText != null)
			{
				var parsedEv:Dynamic = Json.parse(rawEvText);
				if (parsedEv != null)
				{
					if (Reflect.hasField(parsedEv, 'song') && parsedEv.song != null && Reflect.hasField(parsedEv.song, 'events'))
						inspectEventsList(cast parsedEv.song.events);
					else if (Reflect.hasField(parsedEv, 'events'))
						inspectEventsList(cast parsedEv.events);
				}
			}
		}
		catch (e:Dynamic) {}

		try
		{
			var preloadPath:String = Paths.json('$folder/preload');
			var rawPreload:String = readLocalOrAssetText(preloadPath);
			if (rawPreload != null)
			{
				var pJson:Dynamic = Json.parse(rawPreload);
				if (pJson != null)
				{
					for (asset in Reflect.fields(pJson))
						addAmbiguousCandidate(asset);
				}
			}
		}
		catch (e:Dynamic) {}

		// 3. Scan ONLY active Lua & HScript files for this song!
		var scriptPaths:Array<String> = [];
		var scannedScripts:Map<String, Bool> = new Map();

		function queueScriptFile(fullPath:String):Void
		{
			if (fullPath == null) return;
			var norm:String = fullPath.replace('\\', '/');
			var low:String = norm.toLowerCase();
			if ((!low.endsWith('.lua') && !low.endsWith('.hx')) || scannedScripts.exists(low))
				return;
			if (Paths.fastExists(norm))
			{
				scannedScripts.set(low, true);
				scriptPaths.push(norm);
			}
		}

		function queueScriptsInModRelDir(relDir:String):Void
		{
			for (dir in Mods.directoriesWithFile(Paths.getSharedPath(), relDir))
			{
				var normDir:String = dir.replace('\\', '/');
				if (normDir.startsWith('assets/')) continue;
				if (!normDir.endsWith('/')) normDir += '/';
				for (entry in Paths.readDirectory(normDir))
				{
					var entryPath:String = normDir + entry;
					var lowEntry:String = entry.toLowerCase();
					if (lowEntry.endsWith('.lua') || lowEntry.endsWith('.hx'))
						queueScriptFile(entryPath);
					else if (Paths.fastIsDirectory(entryPath))
					{
						for (subEntry in Paths.readDirectory(entryPath))
							queueScriptFile(entryPath + '/' + subEntry);
					}
				}
			}
		}

		function queueNamedModScript(relNoExt:String):Void
		{
			queueScriptFile(Paths.modFolders(relNoExt + '.lua'));
			queueScriptFile(Paths.modFolders(relNoExt + '.hx'));
		}

		queueScriptsInModRelDir('scripts/');
		queueScriptsInModRelDir('data/$folder/');
		queueScriptFile(Paths.modFolders('data/LoadingScreen.hx'));

		// Inspect data/<folder>/*.json for dialogue portraits/boxes if present
		for (dir in Mods.directoriesWithFile(Paths.getSharedPath(), 'data/$folder/'))
		{
			var normDir:String = dir.replace('\\', '/');
			if (normDir.startsWith('assets/')) continue;
			if (!normDir.endsWith('/')) normDir += '/';
			for (entry in Paths.readDirectory(normDir))
			{
				if (entry.toLowerCase().contains('dialogue') && entry.toLowerCase().endsWith('.json'))
				{
					try
					{
						var dText:String = readLocalOrAssetText(normDir + entry);
						if (dText != null)
							extractStringsFromSource(dText, addAmbiguousCandidate, function(pref:String) {
								addTarget('P', 'images/' + pref);
								addTarget('P', 'sounds/' + pref);
							}, addCharName, addStageName, addEventName);
					}
					catch (e:Dynamic) {}
				}
			}
		}

		// Iteratively resolve stages, characters, events, notetypes, and their scripts!
		var stageIdx:Int = 0;
		var charIdx:Int = 0;
		var eventIdx:Int = 0;
		var noteIdx:Int = 0;
		var scriptIdx:Int = 0;

		var guardRounds:Int = 0;
		while (guardRounds < 8 && (stageIdx < stagesToInspect.length || charIdx < charsToInspect.length || eventIdx < eventsUsed.length || noteIdx < noteTypesUsed.length || scriptIdx < scriptPaths.length))
		{
			guardRounds++;

			while (stageIdx < stagesToInspect.length)
			{
				var stName:String = stagesToInspect[stageIdx++];
				queueNamedModScript('stages/' + stName);
				try
				{
					var stData:StageFile = StageData.getStageFile(stName);
					if (stData != null)
					{
						if (stData.preload != null)
							for (asset in Reflect.fields(stData.preload))
								addAmbiguousCandidate(asset);

						if (stData.objects != null)
							for (obj in stData.objects)
								if (obj != null && obj.image != null)
									addImageKey(obj.image);

						if (stData.stageUI != null && stData.stageUI.trim().length > 0 && stData.stageUI.trim() != 'normal')
							addTarget('D', 'images/' + stData.stageUI.trim() + 'UI');
						if (stData.isPixelStage == true)
							addTarget('D', 'images/pixelUI');
					}
				}
				catch (e:Dynamic) {}
			}

			while (charIdx < charsToInspect.length)
			{
				var chName:String = charsToInspect[charIdx++];
				queueNamedModScript('characters/' + chName);
				try
				{
					var chPath:String = Paths.getPath('characters/$chName.json', TEXT);
					var rawChar:String = readLocalOrAssetText(chPath);
					if (rawChar != null)
					{
						var chJson:Dynamic = Json.parse(rawChar);
						if (chJson != null)
						{
							if (chJson.image != null)
								addImageKey(Std.string(chJson.image));
							if (chJson.healthicon != null)
							{
								var ic:String = Std.string(chJson.healthicon).trim();
								if (ic.length > 0)
								{
									addImageKey('icons/' + ic);
									addImageKey('icons/icon-' + ic);
								}
							}
							if (chJson.gameover_character != null)
								addCharName(Std.string(chJson.gameover_character));
						}
					}
				}
				catch (e:Dynamic) {}
			}

			while (eventIdx < eventsUsed.length)
			{
				var evN:String = eventsUsed[eventIdx++];
				queueNamedModScript('custom_events/' + evN);
			}

			while (noteIdx < noteTypesUsed.length)
			{
				var ntN:String = noteTypesUsed[noteIdx++];
				queueNamedModScript('custom_notetypes/' + ntN);
			}

			while (scriptIdx < scriptPaths.length)
			{
				var sp:String = scriptPaths[scriptIdx++];
				try
				{
					var src:String = readLocalOrAssetText(sp);
					if (src != null && src.length > 0)
						extractStringsFromSource(src, addAmbiguousCandidate, function(pref:String) {
							var cp:String = pref.trim().replace('\\', '/');
							while (cp.startsWith('/')) cp = cp.substr(1);
							if (cp.length == 0) return;
							var lowCp:String = cp.toLowerCase();
							if (lowCp.startsWith('images/') || lowCp.startsWith('sounds/') || lowCp.startsWith('music/') || lowCp.startsWith('videos/'))
								addTarget('P', cp);
							else
							{
								addTarget('P', 'images/' + cp);
								addTarget('P', 'sounds/' + cp);
								addTarget('P', 'videos/' + cp);
							}
						}, addCharName, addStageName, addEventName);
				}
				catch (e:Dynamic) {}
			}
		}

		return out;
	}

	private static function readLocalOrAssetText(path:String):String
	{
		if (path == null || path.length == 0) return null;
		try
		{
			if (Paths.fastModOrDiskExists(path))
				return Paths.getCachedText(path);
			if (openfl.utils.Assets.exists(path))
				return lime.utils.Assets.getText(path);
		}
		catch (e:Dynamic) {}
		return null;
	}

	private static function isPureNumber(s:String):Bool
	{
		if (s == null || s.length == 0) return true;
		for (i in 0...s.length)
		{
			var c:Int = s.charCodeAt(i);
			if (!((c >= '0'.code && c <= '9'.code) || c == '.'.code || c == '-'.code || c == '+'.code || c == ','.code || c == ' '.code))
				return false;
		}
		return true;
	}

	private static function extractStringsFromSource(
		src:String,
		onAsset:String->Void,
		onPrefix:String->Void,
		onChar:String->Void,
		onStage:String->Void,
		onEvent:String->Void):Void
	{
		var len:Int = src.length;
		var i:Int = 0;
		var prevIdent:String = '';
		var recentIdents:Array<String> = [];

		while (i < len)
		{
			var ch:Int = src.charCodeAt(i);

			// Skip line comments (-- in Lua, // in HScript)
			if (ch == '-'.code && i + 1 < len && src.charCodeAt(i + 1) == '-'.code)
			{
				if (i + 3 < len && src.charCodeAt(i + 2) == '['.code && src.charCodeAt(i + 3) == '['.code)
				{
					var endBlk:Int = src.indexOf(']]', i + 4);
					i = (endBlk >= 0) ? (endBlk + 2) : len;
					continue;
				}
				while (i < len && src.charCodeAt(i) != '\n'.code) i++;
				continue;
			}
			if (ch == '/'.code && i + 1 < len)
			{
				var nx:Int = src.charCodeAt(i + 1);
				if (nx == '/'.code)
				{
					while (i < len && src.charCodeAt(i) != '\n'.code) i++;
					continue;
				}
				if (nx == '*'.code)
				{
					var endC:Int = src.indexOf('*/', i + 2);
					i = (endC >= 0) ? (endC + 2) : len;
					continue;
				}
			}

			// Track identifiers before '(' or '=' so we recognize addCharacterToList / triggerEvent / characterName
			if ((ch >= 'a'.code && ch <= 'z'.code) || (ch >= 'A'.code && ch <= 'Z'.code) || ch == '_'.code)
			{
				var idStart:Int = i;
				i++;
				while (i < len)
				{
					var ic:Int = src.charCodeAt(i);
					if ((ic >= 'a'.code && ic <= 'z'.code) || (ic >= 'A'.code && ic <= 'Z'.code) || (ic >= '0'.code && ic <= '9'.code) || ic == '_'.code)
						i++;
					else
						break;
				}
				prevIdent = src.substr(idStart, i - idStart).toLowerCase();
				recentIdents.push(prevIdent);
				if (recentIdents.length > 4) recentIdents.shift();
				continue;
			}

			// Extract single or double quoted string literals
			if (ch == '\''.code || ch == '"'.code)
			{
				var quote:Int = ch;
				i++;
				var buf:StringBuf = new StringBuf();
				var valid:Bool = true;
				while (i < len)
				{
					var sc:Int = src.charCodeAt(i);
					if (sc == quote)
					{
						i++;
						break;
					}
					if (sc == '\n'.code || sc == '\r'.code)
					{
						valid = false;
						break;
					}
					if (sc == '\\'.code && i + 1 < len)
					{
						i++;
						var esc:Int = src.charCodeAt(i);
						if (esc == '\''.code || esc == '"'.code || esc == '\\'.code || esc == '/'.code)
							buf.addChar(esc);
						else
							valid = false;
						i++;
						continue;
					}
					buf.addChar(sc);
					i++;
				}

				if (valid)
				{
					var lit:String = buf.toString().trim();
					if (lit.length > 0 && lit.length <= 110 && !isPureNumber(lit) && !isIgnoredKeyword(lit))
					{
						var ctxFn:String = recentIdents.length > 0 ? recentIdents[recentIdents.length - 1] : '';
						if (ctxFn == 'addcharactertolist' || ctxFn == 'charactername' || ctxFn == 'character')
							onChar(lit);
						else if (ctxFn == 'triggerevent')
							onEvent(lit);
						else if (ctxFn == 'changestage')
							onStage(lit);

						// If literal ends with '_' or '-' right before string concatenation '..' or '+', treat as prefix!
						var peekIdx:Int = i;
						while (peekIdx < len && (src.charCodeAt(peekIdx) == ' '.code || src.charCodeAt(peekIdx) == '\t'.code)) peekIdx++;
						var isConcatPrefix:Bool = false;
						if (peekIdx < len)
						{
							var pc:Int = src.charCodeAt(peekIdx);
							if (pc == '+'.code || (pc == '.'.code && peekIdx + 1 < len && src.charCodeAt(peekIdx + 1) == '.'.code))
								isConcatPrefix = true;
						}

						if (isConcatPrefix && lit.length >= 2 && !lit.endsWith('/'))
						{
							onPrefix(lit);
						}
						else
						{
							onAsset(lit);
						}
					}
				}
				continue;
			}

			if (ch == ';'.code || ch == '\n'.code)
			{
				if (recentIdents.length > 0) recentIdents = [];
			}

			i++;
		}
	}

	private static var _ignoredKeywords:Map<String, Bool> = null;
	private static function isIgnoredKeyword(s:String):Bool
	{
		if (_ignoredKeywords == null)
		{
			_ignoredKeywords = new Map();
			for (w in [
				'true', 'false', 'null', 'nil', 'none', 'camgame', 'camhud', 'camother',
				'boyfriend', 'dad', 'gf', 'boyfriendgroup', 'dadgroup', 'gfgroup',
				'left', 'down', 'up', 'right', 'linear', 'quadin', 'quadout', 'quadinout',
				'cubein', 'cubeout', 'cubeinout', 'quartin', 'quartout', 'quartinout',
				'quintin', 'quintout', 'quintinout', 'sinein', 'sineout', 'sineinout',
				'expoin', 'expoout', 'expoinout', 'circin', 'circout', 'circinout',
				'elasticin', 'elasticout', 'elasticinout', 'backin', 'backout', 'backinout',
				'bouncein', 'bounceout', 'bounceinout', 'flxcolor', 'add', 'multiply', 'screen',
				'normal', 'x', 'y', 'alpha', 'angle', 'scale.x', 'scale.y', 'visible', 'antialiasing'
			])
				_ignoredKeywords.set(w, true);
		}
		return _ignoredKeywords.exists(s.toLowerCase());
	}
}
#end
