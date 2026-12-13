package objects;

class HealthIcon extends FlxSprite
{
	public var sprTracker:FlxSprite;
	private var isPlayer:Bool = false;
	private var char:String = '';
	public var pendingChar:String = null;
	public var pendingModDir:String = null;
	private var _pendingAllowGPU:Bool = true;

	public function new(char:String = 'face', isPlayer:Bool = false, ?allowGPU:Bool = true, ?deferLoad:Bool = false)
	{
		super();
		this.isPlayer = isPlayer;
		if (deferLoad)
		{
			this.pendingChar = char;
			this._pendingAllowGPU = (allowGPU != false);
			var placeholder = Paths.image('icons/icon-face', allowGPU);
			if (placeholder != null)
			{
				var iSize:Float = Math.max(1, Math.round(placeholder.width / placeholder.height));
				loadGraphic(placeholder, true, Math.floor(placeholder.width / iSize), Math.floor(placeholder.height));
				iconOffsets[0] = (width - 150) / iSize;
				iconOffsets[1] = (height - 150) / iSize;
				updateHitbox();
			}
		}
		else
		{
			changeIcon(char, allowGPU);
		}
		scrollFactor.set();
	}

	public function ensureLoaded():Bool
	{
		if (pendingChar == null)
			return false;

		var targetChar:String = pendingChar;
		pendingChar = null;
		#if MODS_ALLOWED
		var prevMod:String = Mods.currentModDirectory;
		Mods.currentModDirectory = (pendingModDir != null) ? pendingModDir : '';
		changeIcon(targetChar, _pendingAllowGPU);
		Mods.currentModDirectory = prevMod;
		#else
		changeIcon(targetChar, _pendingAllowGPU);
		#end
		return true;
	}

	override function update(elapsed:Float)
	{
		super.update(elapsed);

		if (sprTracker != null)
			setPosition(sprTracker.x + sprTracker.width + 12, sprTracker.y - 30);
	}

	private var iconOffsets:Array<Float> = [0, 0];
	public function changeIcon(char:String, ?allowGPU:Bool = true) {
		if(this.char != char) {
			var name:String = 'icons/' + char;
			if(!Paths.fileExists('images/' + name + '.png', IMAGE)) name = 'icons/icon-' + char; //Older versions of psych engine's support
			if(!Paths.fileExists('images/' + name + '.png', IMAGE)) name = 'icons/icon-face'; //Prevents crash from missing icon
			
			var graphic = Paths.image(name, allowGPU);
			var iSize:Float = Math.round(graphic.width / graphic.height);
			loadGraphic(graphic, true, Math.floor(graphic.width / iSize), Math.floor(graphic.height));
			iconOffsets[0] = (width - 150) / iSize;
			iconOffsets[1] = (height - 150) / iSize;
			updateHitbox();

			animation.add(char, [for(i in 0...frames.frames.length) i], 0, false, isPlayer);
			animation.play(char);
			this.char = char;

			if(char.endsWith('-pixel'))
				antialiasing = false;
			else
				antialiasing = ClientPrefs.data.antialiasing;
		}
	}

	public var autoAdjustOffset:Bool = true;
	override function updateHitbox()
	{
		super.updateHitbox();
		if(autoAdjustOffset)
		{
			offset.x = iconOffsets[0];
			offset.y = iconOffsets[1];
		}
	}

	public function getCharacter():String {
		return char;
	}
}
