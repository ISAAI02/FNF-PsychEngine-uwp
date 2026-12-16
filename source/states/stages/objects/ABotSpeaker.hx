package states.stages.objects;

#if funkin.vis
import funkin.vis.dsp.SpectralAnalyzer;
#end

class ABotSpeaker extends FlxSpriteGroup
{
	final VIZ_MAX = 7; //ranges from viz1 to viz7
	final VIZ_POS_X:Array<Float> = [0, 59, 56, 66, 54, 52, 51];
	final VIZ_POS_Y:Array<Float> = [0, -8, -3.5, -0.4, 0.5, 4.7, 7];

	public var bg:FlxSprite;
	public var vizSprites:Array<FlxSprite> = [];
	public var eyeBg:FlxSprite;
	public var eyes:FlxAnimate;
	public var speaker:FlxAnimate;

	#if funkin.vis
	var analyzer:SpectralAnalyzer;
	@:noCompletion var _analyzerSource:Dynamic = null;
	#end
	var volumes:Array<Float> = [];

	public var snd(default, set):FlxSound;
	function set_snd(changed:FlxSound)
	{
		snd = changed;
		#if funkin.vis
		initAnalyzer();
		#end
		return snd;
	}

	public function new(x:Float = 0, y:Float = 0)
	{
		super(x, y);

		var antialias = ClientPrefs.data.antialiasing;

		bg = new FlxSprite(90, 20).loadGraphic(Paths.image('abot/stereoBG'));
		bg.antialiasing = antialias;
		add(bg);

		var vizX:Float = 0;
		var vizY:Float = 0;
		var vizFrames = Paths.getSparrowAtlas('abot/aBotViz');
		for (i in 1...VIZ_MAX+1)
		{
			volumes.push(0.0);
			vizX += VIZ_POS_X[i-1];
			vizY += VIZ_POS_Y[i-1];
			var viz:FlxSprite = new FlxSprite(vizX + 140, vizY + 74);
			if (vizFrames != null)
			{
				viz.frames = vizFrames;
				viz.animation.addByPrefix('VIZ', 'viz$i', 0);
				viz.animation.play('VIZ', true);
				if (viz.animation.curAnim != null)
					viz.animation.curAnim.finish(); //make it go to the lowest point
			}
			viz.antialiasing = antialias;
			vizSprites.push(viz);
			viz.updateHitbox();
			viz.centerOffsets();
			add(viz);
		}

		eyeBg = new FlxSprite(-30, 215).makeGraphic(1, 1, FlxColor.WHITE);
		eyeBg.scale.set(160, 60);
		eyeBg.updateHitbox();
		add(eyeBg);

		eyes = new FlxAnimate(-10, 230);
		Paths.loadAnimateAtlas(eyes, 'abot/systemEyes');
		if (eyes.anim != null)
		{
			eyes.anim.addBySymbolIndices('lookleft', 'a bot eyes lookin', [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17], 24, false);
			eyes.anim.addBySymbolIndices('lookright', 'a bot eyes lookin', [18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35], 24, false);
			eyes.anim.play('lookright', true);
			if (eyes.anim.length > 0)
				eyes.anim.curFrame = eyes.anim.length - 1;
		}
		add(eyes);

		speaker = new FlxAnimate(-65, -10);
		Paths.loadAnimateAtlas(speaker, 'abot/abotSystem');
		if (speaker.anim != null)
		{
			speaker.anim.addBySymbol('anim', 'Abot System', 24, false);
			speaker.anim.play('anim', true);
			if (speaker.anim.length > 0)
				speaker.anim.curFrame = speaker.anim.length - 1;
		}
		speaker.antialiasing = antialias;
		add(speaker);
	}

	#if funkin.vis
	var levels:Array<Bar>;
	var levelMax:Int = 0;
	override function update(elapsed:Float):Void
	{
		super.update(elapsed);
		if(snd == null || !snd.playing) return;

		@:privateAccess
		var src = (snd._channel != null) ? snd._channel.__audioSource : null;
		var buf = (src != null) ? src.buffer : null;
		if (src == null || buf == null || buf.data == null || buf.channels <= 0 || buf.sampleRate <= 0 || buf.bitsPerSample <= 0)
		{
			analyzer = null;
			_analyzerSource = null;
			return;
		}

		if (analyzer == null || _analyzerSource != src)
		{
			initAnalyzer();
			if (analyzer == null) return;
		}

		final bytesPerSample:Int = Std.int(buf.bitsPerSample / 8);
		final frameBytes:Int = buf.channels * bytesPerSample;
		final dataLen:Int = buf.data.length;
		final curMs:Float = src.currentTime;
		if (frameBytes <= 0 || dataLen <= 0 || curMs < 0 || snd.time < 0 || snd.length <= 0 || snd.time >= snd.length - 50)
			return;
		final sampleIdx:Float = (curMs / 1000.0) * buf.sampleRate;
		if ((sampleIdx + analyzer.fftN + 16) * frameBytes >= dataLen)
			return;

		try
		{
			levels = analyzer.getLevels(levels);
		}
		catch (e:Dynamic)
		{
			return;
		}
		if (levels == null) return;
		var oldLevelMax = levelMax;
		levelMax = 0;
		for (i in 0...Std.int(Math.min(vizSprites.length, levels.length)))
		{
			if (levels[i] == null || Math.isNaN(levels[i].value)) continue;
			var animFrame:Int = Math.round(levels[i].value * 5);
			animFrame = Std.int(Math.abs(FlxMath.bound(animFrame, 0, 5) - 5)); // shitty dumbass flip, cuz dave got da shit backwards lol!

			if (vizSprites[i] != null && vizSprites[i].animation != null && vizSprites[i].animation.curAnim != null)
				vizSprites[i].animation.curAnim.curFrame = animFrame;
			levelMax = Std.int(Math.max(levelMax, 5 - animFrame));
		}

		if(levelMax >= 4 && speaker != null && speaker.anim != null)
		{
			//trace(levelMax);
			if(oldLevelMax <= levelMax && (levelMax >= 5 || speaker.anim.curFrame >= 3))
				beatHit();
		}
	}
	#end

	public function beatHit()
	{
		if (speaker != null && speaker.anim != null)
			speaker.anim.play('anim', true);
	}

	#if funkin.vis
	public function initAnalyzer()
	{
		@:privateAccess
		try
		{
			var src = (snd != null && snd._channel != null) ? snd._channel.__audioSource : null;
			if (src == null || src.buffer == null || src.buffer.data == null
				|| src.buffer.channels <= 0 || src.buffer.sampleRate <= 0 || src.buffer.bitsPerSample <= 0)
			{
				analyzer = null;
				_analyzerSource = null;
				return;
			}
			analyzer = new SpectralAnalyzer(src, 7, 0.1, 40);
			_analyzerSource = src;
		
			#if !web
			// On native it uses FFT stuff that isn't as optimized as the direct browser stuff we use on HTML5
			// So we want to manually change it!
			analyzer.fftN = 256;
			#end
		}
		catch (e:Dynamic)
		{
			analyzer = null;
			_analyzerSource = null;
		}
	}
	#end

	var lookingAtRight:Bool = true;
	public function lookLeft()
	{
		if(lookingAtRight && eyes != null && eyes.anim != null) eyes.anim.play('lookleft', true);
		lookingAtRight = false;
	}
	public function lookRight()
	{
		if(!lookingAtRight && eyes != null && eyes.anim != null) eyes.anim.play('lookright', true);
		lookingAtRight = true;
	}

	override public function destroy():Void
	{
		#if funkin.vis
		analyzer = null;
		_analyzerSource = null;
		levels = null;
		#end
		snd = null;
		super.destroy();
	}
}
