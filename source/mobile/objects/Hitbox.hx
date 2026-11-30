/*
 * Copyright (C) 2025 Mobile Porting Team
 * Four-Lanes & V-Slice (Arrows) hitbox metrics adapted from official FunkinCrew/funkin (FunkinHitbox.hx).
 */

package mobile.objects;

import openfl.display.BitmapData;
import openfl.display.Shape;
import openfl.geom.Matrix;
import flixel.graphics.FlxGraphic;
import flixel.util.FlxSignal.FlxTypedSignal;
import states.PlayState;

class Hitbox extends MobileInputManager implements IMobileControls
{
	final offsetFir:Int = 0;
	final offsetSec:Int = Std.int(FlxG.height / 4);

	public var buttonLeft:TouchButton = new TouchButton(0, 0, [MobileInputID.HITBOX_LEFT, MobileInputID.NOTE_LEFT]);
	public var buttonDown:TouchButton = new TouchButton(0, 0, [MobileInputID.HITBOX_DOWN, MobileInputID.NOTE_DOWN]);
	public var buttonUp:TouchButton = new TouchButton(0, 0, [MobileInputID.HITBOX_UP, MobileInputID.NOTE_UP]);
	public var buttonRight:TouchButton = new TouchButton(0, 0, [MobileInputID.HITBOX_RIGHT, MobileInputID.NOTE_RIGHT]);
	public var buttonExtra:TouchButton = new TouchButton(0, 0, [MobileInputID.EXTRA_1]);
	public var buttonExtra2:TouchButton = new TouchButton(0, 0, [MobileInputID.EXTRA_2]);

	public var directionButtons:Array<Array<TouchButton>> = [[], [], [], []];

	public var instance:MobileInputManager;
	public var onButtonDown:FlxTypedSignal<TouchButton->Void> = new FlxTypedSignal<TouchButton->Void>();
	public var onButtonUp:FlxTypedSignal<TouchButton->Void> = new FlxTypedSignal<TouchButton->Void>();
	public var isVSlice:Bool = false;

	static final DEFAULT_FUNKIN_COLORS:Array<Int> = [0xFFC34B9A, 0xFF00FFFF, 0xFF12FB06, 0xFFF9393F];

	public function new(?extraMode:ExtraActions = NONE, vsliceMode:Bool = false)
	{
		super();
		this.isVSlice = vsliceMode;

		var dirIDs:Array<Array<MobileInputID>> = [
			[MobileInputID.HITBOX_LEFT, MobileInputID.NOTE_LEFT],
			[MobileInputID.HITBOX_DOWN, MobileInputID.NOTE_DOWN],
			[MobileInputID.HITBOX_UP, MobileInputID.NOTE_UP],
			[MobileInputID.HITBOX_RIGHT, MobileInputID.NOTE_RIGHT]
		];

		var activeColors:Array<Int> = getActiveNoteColors();

		if (isVSlice)
		{
			var vsliceX:Array<Float> = [224, 418, 718, 912];
			var baseY:Float = FlxG.height - 184;

			buttonLeft = registerDirButton(0, createVSliceHint(vsliceX[0], baseY, 0, activeColors[0]), dirIDs[0]);
			buttonDown = registerDirButton(1, createVSliceHint(vsliceX[1], baseY, 1, activeColors[1]), dirIDs[1]);
			buttonUp = registerDirButton(2, createVSliceHint(vsliceX[2], baseY, 2, activeColors[2]), dirIDs[2]);
			buttonRight = registerDirButton(3, createVSliceHint(vsliceX[3], baseY, 3, activeColors[3]), dirIDs[3]);

			addExtraHints(extraMode);
		}
		else
		{
			var laneW:Int = Math.floor(FlxG.width / 4);
			if (extraMode == NONE)
			{
				var isTop:Bool = !ClientPrefs.data.hitboxPos;
				buttonLeft = registerDirButton(0, createHint(0, 0, laneW, FlxG.height, activeColors[0], isTop), dirIDs[0]);
				buttonDown = registerDirButton(1, createHint(laneW, 0, laneW, FlxG.height, activeColors[1], isTop), dirIDs[1]);
				buttonUp = registerDirButton(2, createHint(laneW * 2, 0, laneW, FlxG.height, activeColors[2], isTop), dirIDs[2]);
				buttonRight = registerDirButton(3, createHint(laneW * 3, 0, laneW, FlxG.height, activeColors[3], isTop), dirIDs[3]);
			}
			else
			{
				var laneH:Int = Std.int(FlxG.height / 4) * 3;
				buttonLeft = registerDirButton(0, createHint(0, offsetSec, laneW, laneH, activeColors[0], false), dirIDs[0]);
				buttonDown = registerDirButton(1, createHint(laneW, offsetSec, laneW, laneH, activeColors[1], false), dirIDs[1]);
				buttonUp = registerDirButton(2, createHint(laneW * 2, offsetSec, laneW, laneH, activeColors[2], false), dirIDs[2]);
				buttonRight = registerDirButton(3, createHint(laneW * 3, offsetSec, laneW, laneH, activeColors[3], false), dirIDs[3]);
				addExtraHints(extraMode);
			}
		}

		scrollFactor.set();
		updateTrackedButtons();

		instance = this;
	}

	private function getActiveNoteColors():Array<Int>
	{
		var prefsData = ClientPrefs.data.dynamicColors ? ClientPrefs.data : ClientPrefs.defaultData;
		if (prefsData != null && prefsData.arrowRGB != null && prefsData.arrowRGB.length >= 4)
		{
			return [
				prefsData.arrowRGB[0][0],
				prefsData.arrowRGB[1][0],
				prefsData.arrowRGB[2][0],
				prefsData.arrowRGB[3][0]
			];
		}
		return DEFAULT_FUNKIN_COLORS.copy();
	}

	private function registerDirButton(dir:Int, btn:TouchButton, ids:Array<MobileInputID>):TouchButton
	{
		btn.IDs = ids.copy();
		directionButtons[dir].push(btn);
		add(btn);
		return btn;
	}

	private function addExtraHints(extraMode:ExtraActions):Void
	{
		switch (extraMode)
		{
			case SINGLE:
				buttonExtra = createHint(0, offsetFir, FlxG.width, Std.int(FlxG.height / 4), 0xFF0066FF, true);
				buttonExtra.IDs = [MobileInputID.EXTRA_1];
				add(buttonExtra);
			case DOUBLE:
				buttonExtra2 = createHint(Std.int(FlxG.width / 2), offsetFir, Std.int(FlxG.width / 2), Std.int(FlxG.height / 4), 0xFFA6FF00, true);
				buttonExtra2.IDs = [MobileInputID.EXTRA_2];
				add(buttonExtra2);
				buttonExtra = createHint(0, offsetFir, Std.int(FlxG.width / 2), Std.int(FlxG.height / 4), 0xFF0066FF, true);
				buttonExtra.IDs = [MobileInputID.EXTRA_1];
				add(buttonExtra);
			case NONE:
		}
	}

	public function applyButtonColors(arrowRGB:Array<Array<FlxColor>>):Void
	{
		if (arrowRGB == null || arrowRGB.length < 4)
			return;

		for (dir in 0...4)
		{
			var col:FlxColor = arrowRGB[dir][0];
			for (btn in directionButtons[dir])
			{
				if (btn == null)
					continue;
				btn.color = col;
				if (btn.label != null)
				{
					btn.label.color = col;
					btn.label.updateColorTransform();
				}
			}
		}
	}

	override function destroy()
	{
		super.destroy();
		onButtonUp.destroy();
		onButtonDown.destroy();
		directionButtons = [[], [], [], []];

		for (fieldName in Reflect.fields(this))
		{
			var field = Reflect.field(this, fieldName);
			if (Std.isOfType(field, TouchButton))
				Reflect.setField(this, fieldName, FlxDestroyUtil.destroy(field));
		}
	}

	private function isInPlayState():Bool
	{
		return (PlayState.instance != null && FlxG.state == PlayState.instance);
	}

	private function createHint(X:Float, Y:Float, Width:Int, Height:Int, Color:Int = 0xFFFFFF, isTop:Bool = false):TouchButton
	{
		var hint = new TouchButton(X, Y);
		hint.statusAlphas = [];
		hint.statusIndicatorType = NONE;
		hint.loadGraphic(createHintGraphic(Width, Height, false, isTop));

		var hbType:String = ClientPrefs.data.hitboxType;
		var isLineType:Bool = (hbType == "Hitbox Line");
		var isFunkinDualBar:Bool = (hbType == "Gradient");

		hint.label = new FlxSprite();
		hint.labelStatusDiff = (hbType != "Hidden" && !isLineType) ? ClientPrefs.data.controlsAlpha : 0.00001;

		if (isFunkinDualBar)
		{
			hint.label.loadGraphic(createFunkinDualLabelGraphic(Width, Height, Math.floor(Height * 0.035)));
		}
		else
		{
			hint.label.loadGraphic(createHintGraphic(Width, Math.floor(Height * 0.035), true, isTop));
			if (!isTop)
				hint.label.offset.y -= (hint.height - hint.label.height) / 2;
			else
				hint.label.offset.y += (hint.height - hint.label.height) / 2;
		}

		if (hbType != "Hidden")
		{
			var hintTween:FlxTween = null;
			var hintLaneTween:FlxTween = null;
			var pressTime:Float = isFunkinDualBar ? 0.01 : (ClientPrefs.data.controlsAlpha / 100);
			var releaseTime:Float = isFunkinDualBar ? 0.01 : (ClientPrefs.data.controlsAlpha / 10);
			var maxAlpha:Float = isFunkinDualBar ? Math.min(1.0, ClientPrefs.data.controlsAlpha * 0.65) : ClientPrefs.data.controlsAlpha;
			var labelRestAlpha:Float = isFunkinDualBar ? Math.min(1.0, ClientPrefs.data.controlsAlpha * 0.65) : ClientPrefs.data.controlsAlpha;

			hint.onDown.callback = function()
			{
				onButtonDown.dispatch(hint);

				if (hintTween != null)
					hintTween.cancel();
				if (hintLaneTween != null)
					hintLaneTween.cancel();

				hintTween = FlxTween.tween(hint, {alpha: maxAlpha}, pressTime, {
					ease: FlxEase.circInOut,
					onComplete: (twn:FlxTween) -> hintTween = null
				});

				if (!isLineType)
				{
					hintLaneTween = FlxTween.tween(hint.label, {alpha: 0.00001}, releaseTime, {
						ease: FlxEase.circInOut,
						onComplete: (twn:FlxTween) -> hintLaneTween = null
					});
				}
			};

			hint.onOut.callback = hint.onUp.callback = function()
			{
				onButtonUp.dispatch(hint);

				if (hintTween != null)
					hintTween.cancel();
				if (hintLaneTween != null)
					hintLaneTween.cancel();

				hintTween = FlxTween.tween(hint, {alpha: 0.00001}, releaseTime, {
					ease: FlxEase.circInOut,
					onComplete: (twn:FlxTween) -> hintTween = null
				});

				if (!isLineType)
				{
					hintLaneTween = FlxTween.tween(hint.label, {alpha: labelRestAlpha}, pressTime, {
						ease: FlxEase.circInOut,
						onComplete: (twn:FlxTween) -> hintLaneTween = null
					});
				}
			};
		}
		else
		{
			hint.onDown.callback = () -> onButtonDown.dispatch(hint);
			hint.onOut.callback = hint.onUp.callback = () -> onButtonUp.dispatch(hint);
		}

		hint.immovable = hint.multiTouch = true;
		hint.solid = hint.moves = false;
		hint.alpha = 0.00001;
		hint.label.alpha = (hbType != "Hidden" && !isLineType) ? (isFunkinDualBar ? Math.min(1.0, ClientPrefs.data.controlsAlpha * 0.65) : ClientPrefs.data.controlsAlpha) : 0.00001;
		hint.canChangeLabelAlpha = false;
		hint.label.antialiasing = hint.antialiasing = ClientPrefs.data.antialiasing;
		hint.color = Color;
		#if FLX_DEBUG
		hint.ignoreDrawDebug = true;
		#end
		return hint;
	}

	private function createFunkinDualLabelGraphic(Width:Int, Height:Int, LabelHeight:Int):FlxGraphic
	{
		var shape:Shape = new Shape();
		shape.graphics.beginFill(0, 0);
		shape.graphics.drawRect(0, 0, Width, Height);
		shape.graphics.endFill();

		var topMatrix:Matrix = new Matrix();
		topMatrix.createGradientBox(Width, LabelHeight, Math.PI / 2, 0, 0);
		shape.graphics.beginGradientFill(LINEAR, [0xFFFFFF, 0xFFFFFF], [1, 0], [0, 255], topMatrix);
		shape.graphics.drawRect(0, 0, Width, LabelHeight);
		shape.graphics.endFill();

		var botMatrix:Matrix = new Matrix();
		botMatrix.createGradientBox(Width, LabelHeight, Math.PI / 2, 0, Height - LabelHeight);
		shape.graphics.beginGradientFill(LINEAR, [0xFFFFFF, 0xFFFFFF], [0, 1], [0, 255], botMatrix);
		shape.graphics.drawRect(0, Height - LabelHeight, Width, LabelHeight);
		shape.graphics.endFill();

		var bitmap:BitmapData = new BitmapData(Width, Height, true, 0);
		bitmap.draw(shape);
		return FlxG.bitmap.add(bitmap);
	}

	function createHintGraphic(Width:Int, Height:Int, isLane:Bool = false, isTop:Bool = false):FlxGraphic
	{
		var shape:Shape = new Shape();
		var hbType:String = ClientPrefs.data.hitboxType;

		if (hbType == "Gradient" || hbType == "No Gradient")
		{
			var matrix:Matrix = new Matrix();
			matrix.createGradientBox(Width, Height, 0, 0, 0);

			if (isLane)
				shape.graphics.beginFill(0xFFFFFF);
			else
				shape.graphics.beginGradientFill(RADIAL, [0xFFFFFF, 0xFFFFFF], [0, 1], [60, 255], matrix, PAD, RGB, 0);
			shape.graphics.drawRect(0, 0, Width, Height);
			shape.graphics.endFill();
		}
		else if (hbType == "No Gradient (Old)")
		{
			shape.graphics.beginFill(0xFFFFFF);
			shape.graphics.lineStyle(10, 0xFFFFFF, 1);
			shape.graphics.drawRect(0, 0, Width, Height);
			shape.graphics.endFill();
		}
		else if (hbType == "Hitbox Line")
		{
			var lineHeight:Int = 6;
			var glowHeight:Int = Std.int(Height * 0.175);

			var matrix:Matrix = new Matrix();
			if (isTop)
			{
				matrix.createGradientBox(Width, glowHeight, Math.PI / 2, 0, 0);
				shape.graphics.beginGradientFill(LINEAR, [0xFFFFFF, 0xFFFFFF], [1, 0], [0, 255], matrix);
				shape.graphics.drawRect(0, 0, Width, glowHeight);
				shape.graphics.endFill();

				shape.graphics.beginFill(0xFFFFFF, 1);
				shape.graphics.drawRect(0, 0, Width, lineHeight);
				shape.graphics.endFill();
			}
			else
			{
				matrix.createGradientBox(Width, glowHeight, Math.PI / 2, 0, Height - glowHeight);
				shape.graphics.beginGradientFill(LINEAR, [0xFFFFFF, 0xFFFFFF], [0, 1], [0, 255], matrix);
				shape.graphics.drawRect(0, Height - glowHeight, Width, glowHeight);
				shape.graphics.endFill();

				shape.graphics.beginFill(0xFFFFFF, 1);
				shape.graphics.drawRect(0, Height - lineHeight, Width, lineHeight);
				shape.graphics.endFill();
			}
		}
		else // "Gradient (Box)"
		{
			shape.graphics.beginFill(0xFFFFFF);
			shape.graphics.lineStyle(3, 0xFFFFFF, 1);
			shape.graphics.drawRect(0, 0, Width, Height);
			shape.graphics.lineStyle(0, 0, 0);
			shape.graphics.drawRect(3, 3, Width - 6, Height - 6);
			shape.graphics.endFill();
			if (isLane)
				shape.graphics.beginFill(0xFFFFFF);
			else
				shape.graphics.beginGradientFill(RADIAL, [0xFFFFFF, FlxColor.TRANSPARENT], [1, 0], [0, 255], null, null, null, 0.5);
			shape.graphics.drawRect(3, 3, Width - 6, Height - 6);
			shape.graphics.endFill();
		}

		var bitmap:BitmapData = new BitmapData(Width, Height, true, 0);
		bitmap.draw(shape);

		return FlxG.bitmap.add(bitmap);
	}

	private function createVSliceHint(X:Float, Y:Float, noteData:Int, Color:Int = 0xFFFFFF):TouchButton
	{
		var inPlayState:Bool = isInPlayState();
		var hint = new TouchButton(X, Y);
		hint.statusAlphas = [];
		hint.statusIndicatorType = NONE;

		hint.label = new FlxSprite();
		hint.label.makeGraphic(1, 1, FlxColor.TRANSPARENT);
		hint.label.alpha = 0.00001;
		hint.labelStatusDiff = 0.00001;
		hint.canChangeLabelAlpha = false;

		var hitW:Int = 214;
		var hitH:Int = 948;

		if (!inPlayState)
		{
			hint.frames = Paths.getSparrowAtlas('NOTE_assets');
			switch (noteData % 4)
			{
				case 0:
					hint.animation.addByPrefix('static', 'arrowLEFT');
					hint.animation.addByPrefix('pressed', 'left press', 24, false);
				case 1:
					hint.animation.addByPrefix('static', 'arrowDOWN');
					hint.animation.addByPrefix('pressed', 'down press', 24, false);
				case 2:
					hint.animation.addByPrefix('static', 'arrowUP');
					hint.animation.addByPrefix('pressed', 'up press', 24, false);
				case 3:
					hint.animation.addByPrefix('static', 'arrowRIGHT');
					hint.animation.addByPrefix('pressed', 'right press', 24, false);
			}
			var previewScale:Float = 0.7 * ((FlxG.height / FlxG.width) * 1.95);
			hint.setGraphicSize(Std.int(hint.width * previewScale));
			hint.updateHitbox();
			var visW:Float = hint.width;
			hint.width = 146;
			hint.height = 149;
			hint.x = X + (visW - 146) * 0.5;
			hint.y = Y;
			hint.animation.play('static', true);
			hint.centerOffsets();
			hint.centerOrigin();
			hint.alpha = ClientPrefs.data.controlsAlpha;

			hint.onDown.callback = function()
			{
				onButtonDown.dispatch(hint);
				hint.animation.play('pressed', true);
				hint.centerOffsets();
				hint.centerOrigin();
			};
			hint.onOut.callback = hint.onUp.callback = function()
			{
				onButtonUp.dispatch(hint);
				hint.animation.play('static', true);
				hint.centerOffsets();
				hint.centerOrigin();
			};
		}
		else
		{
			hint.makeGraphic(hitW, hitH, FlxColor.TRANSPARENT);
			hint.x = X - 41.5;
			hint.y = Y - 220.0;
			hint.alpha = 0.00001;
			hint.onDown.callback = () -> onButtonDown.dispatch(hint);
			hint.onOut.callback = hint.onUp.callback = () -> onButtonUp.dispatch(hint);
		}

		hint.immovable = hint.multiTouch = true;
		hint.solid = hint.moves = false;
		hint.antialiasing = ClientPrefs.data.antialiasing;
		hint.color = Color;
		#if FLX_DEBUG
		hint.ignoreDrawDebug = true;
		#end
		return hint;
	}

	/**
	 * Follows playerStrums using FunkinCrew/funkin FunkinHint.follow metrics:
	 *   height = strum.height * 8 + (isPixel ? 118 : 0)
	 *   y      = (strum.y - 220) - (isPixel ? 57.65 : 0)
	 *   outerX = strum.width * 0.35 (+ 43.265 on pixel)
	 * plus centered dual-hit chord bridge between Left/Down and Up/Right.
	 */
	private function alignVSlicePair(btnA:TouchButton, btnB:TouchButton, strumA:FlxSprite, strumB:FlxSprite):Void
	{
		if (strumA == null || strumB == null || btnA == null || btnB == null)
			return;

		var isPix:Bool = PlayState.isPixelStage;
		var yOff:Float = isPix ? 57.65 : 0.0;
		var pixExtraH:Float = isPix ? 118.0 : 0.0;

		var leftStrum:FlxSprite = (strumA.x <= strumB.x) ? strumA : strumB;
		var rightStrum:FlxSprite = (strumA.x <= strumB.x) ? strumB : strumA;
		var leftBtn:TouchButton = (strumA.x <= strumB.x) ? btnA : btnB;
		var rightBtn:TouchButton = (strumA.x <= strumB.x) ? btnB : btnA;

		var outerPadL:Float = (leftStrum.width * 0.35) + (isPix ? 43.265 : 0.0);
		var outerPadR:Float = (rightStrum.width * 0.35) + (isPix ? 43.265 : 0.0);

		var gapLeft:Float = leftStrum.x + leftStrum.width;
		var gapRight:Float = rightStrum.x;
		var rawGap:Float = gapRight - gapLeft;
		var pairMidX:Float = (gapLeft + gapRight) * 0.5;
		var dualHalf:Float = (rawGap > 16.0) ? FlxMath.bound(rawGap * 0.22, 8.0, 16.0) : 8.0;

		var outerLeftX:Float = Math.max(0.0, leftStrum.x - outerPadL);
		var outerRightX:Float = Math.min(FlxG.width * 1.0, rightStrum.x + rightStrum.width + outerPadR);

		leftBtn.x = outerLeftX;
		leftBtn.width = Math.max(32.0, (pairMidX + dualHalf) - outerLeftX);

		rightBtn.x = pairMidX - dualHalf;
		rightBtn.width = Math.max(32.0, outerRightX - rightBtn.x);

		leftBtn.height = leftStrum.height * 8.0 + pixExtraH;
		rightBtn.height = rightStrum.height * 8.0 + pixExtraH;

		leftBtn.y = (leftStrum.y - 220.0) - yOff;
		rightBtn.y = (rightStrum.y - 220.0) - yOff;
	}

	override public function update(elapsed:Float):Void
	{
		super.update(elapsed);

		if (isVSlice && isInPlayState() && PlayState.instance.playerStrums != null && PlayState.instance.playerStrums.length >= 4)
		{
			alignVSlicePair(buttonLeft, buttonDown, PlayState.instance.playerStrums.members[0], PlayState.instance.playerStrums.members[1]);
			alignVSlicePair(buttonUp, buttonRight, PlayState.instance.playerStrums.members[2], PlayState.instance.playerStrums.members[3]);
		}
	}
}
