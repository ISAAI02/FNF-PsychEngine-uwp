/*
 * Copyright (C) 2025 Mobile Porting Team
 * Hitbox schemes & geometry adapted from official FunkinCrew/funkin (FunkinHitbox.hx).
 */

package mobile.objects;

import openfl.display.BitmapData;
import openfl.display.Shape;
import openfl.geom.Matrix;
import openfl.Vector;
import flixel.graphics.FlxGraphic;
import flixel.util.FlxSignal.FlxTypedSignal;
import states.PlayState;

/**
 * Official FunkinHitbox control schemes:
 * - 0 / FourLanes: Classic 4 vertical lanes (with Funkin radial glow + top/bottom edge bars)
 * - 1 / Arrows: V-Slice / FNF Mobile strumline arrows hitbox (follows playerStrums with FunkinHint sizing)
 * - 2 / DoubleThumbTriangle: Dual-thumb 4-way triangular hitboxes on left & right screen halves
 * - 3 / DoubleThumbSquare: Dual-thumb 4-way rectangular/square hitboxes on left & right screen halves
 * - 4 / DoubleThumbDPad: Dual-thumb circular 4-button D-Pads on left & right sides
 */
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
	public var usesBakedCircleColors:Bool = false;

	public var instance:MobileInputManager;
	public var onButtonDown:FlxTypedSignal<TouchButton->Void> = new FlxTypedSignal<TouchButton->Void>();
	public var onButtonUp:FlxTypedSignal<TouchButton->Void> = new FlxTypedSignal<TouchButton->Void>();
	public var isVSlice:Bool = false;
	public var funkinScheme:Int = 0;

	static final DEFAULT_FUNKIN_COLORS:Array<Int> = [0xFFC34B9A, 0xFF00FFFF, 0xFF12FB06, 0xFFF9393F];

	/**
	 * Create the hitbox zone.
	 * @param extraMode Extra button layout (NONE, SINGLE, DOUBLE)
	 * @param vsliceMode Legacy shortcut for Arrows / V-Slice mode
	 * @param schemeOverride 0=FourLanes, 1=Arrows(V-Slice), 2=DoubleThumbTriangle, 3=DoubleThumbSquare, 4=DoubleThumbDPad
	 */
	public function new(?extraMode:ExtraActions = NONE, vsliceMode:Bool = false, schemeOverride:Int = -1)
	{
		super();

		if (schemeOverride >= 0)
			funkinScheme = schemeOverride;
		else
			funkinScheme = vsliceMode ? 1 : 0;

		isVSlice = (funkinScheme == 1);

		var dirIDs:Array<Array<MobileInputID>> = [
			[MobileInputID.HITBOX_LEFT, MobileInputID.NOTE_LEFT],
			[MobileInputID.HITBOX_DOWN, MobileInputID.NOTE_DOWN],
			[MobileInputID.HITBOX_UP, MobileInputID.NOTE_UP],
			[MobileInputID.HITBOX_RIGHT, MobileInputID.NOTE_RIGHT]
		];

		var activeColors:Array<Int> = getActiveNoteColors();

		switch (funkinScheme)
		{
			case 1: // FunkinHitboxControlSchemes.Arrows (V-Slice)
				var vsliceX:Array<Float> = [224, 418, 718, 912];
				var baseY:Float = FlxG.height - 184;

				buttonLeft = registerDirButton(0, createVSliceHint(vsliceX[0], baseY, 0, activeColors[0]), dirIDs[0]);
				buttonDown = registerDirButton(1, createVSliceHint(vsliceX[1], baseY, 1, activeColors[1]), dirIDs[1]);
				buttonUp = registerDirButton(2, createVSliceHint(vsliceX[2], baseY, 2, activeColors[2]), dirIDs[2]);
				buttonRight = registerDirButton(3, createVSliceHint(vsliceX[3], baseY, 3, activeColors[3]), dirIDs[3]);

				addExtraHints(extraMode);

			case 2: // FunkinHitboxControlSchemes.DoubleThumbTriangle
				var playY:Int = (extraMode == NONE) ? 0 : offsetSec;
				var playH:Int = (extraMode == NONE) ? FlxG.height : (Std.int(FlxG.height / 4) * 3);
				var halfW:Int = Math.floor(FlxG.width / 2);
				var quarterW:Int = Math.floor(FlxG.width / 4);
				var halfH:Int = Math.floor(playH / 2);

				for (side in 0...2)
				{
					var xOff:Int = (side == 1) ? halfW : 0;
					registerDirButton(0, createFunkinTriangleHint(xOff, playY, 0, quarterW, playH, activeColors[0]), dirIDs[0]);
					registerDirButton(1, createFunkinTriangleHint(xOff, playY + halfH, 1, halfW, halfH, activeColors[1]), dirIDs[1]);
					registerDirButton(2, createFunkinTriangleHint(xOff, playY, 2, halfW, halfH, activeColors[2]), dirIDs[2]);
					registerDirButton(3, createFunkinTriangleHint(xOff + quarterW, playY, 3, quarterW, playH, activeColors[3]), dirIDs[3]);
				}
				buttonLeft = directionButtons[0][0];
				buttonDown = directionButtons[1][0];
				buttonUp = directionButtons[2][0];
				buttonRight = directionButtons[3][0];

				addExtraHints(extraMode);

			case 3: // FunkinHitboxControlSchemes.DoubleThumbSquare
				var playY:Int = (extraMode == NONE) ? 0 : offsetSec;
				var playH:Int = (extraMode == NONE) ? FlxG.height : (Std.int(FlxG.height / 4) * 3);
				var screenHalf:Int = Math.floor(FlxG.width / 2);
				var hintWidth:Int = Math.floor((FlxG.width / 4) / 2);
				var boxWidth:Int = hintWidth * 2;
				var boxHeight:Int = Math.floor(playH / 2);

				for (side in 0...2)
				{
					var xOff:Int = (side == 1) ? screenHalf : 0;
					registerDirButton(0, createFunkinSquareHint(xOff, playY, hintWidth, playH, activeColors[0]), dirIDs[0]);
					registerDirButton(1, createFunkinSquareHint(xOff + hintWidth, playY + boxHeight, boxWidth, boxHeight, activeColors[1]), dirIDs[1]);
					registerDirButton(2, createFunkinSquareHint(xOff + hintWidth, playY, boxWidth, boxHeight, activeColors[2]), dirIDs[2]);
					registerDirButton(3, createFunkinSquareHint(xOff + hintWidth + boxWidth, playY, hintWidth, playH, activeColors[3]), dirIDs[3]);
				}
				buttonLeft = directionButtons[0][0];
				buttonDown = directionButtons[1][0];
				buttonUp = directionButtons[2][0];
				buttonRight = directionButtons[3][0];

				addExtraHints(extraMode);

			case 4: // FunkinHitboxControlSchemes.DoubleThumbDPad
				usesBakedCircleColors = true;
				var hintSize:Int = 75;
				var outlineThickness:Int = 5;
				var hintsAngles:Array<Float> = [Math.PI, Math.PI * 0.5, Math.PI * 1.5, 0.0];
				var hintsZoneRadius:Int = 115;

				for (side in 0...2)
				{
					for (j in 0...4)
					{
						var cx:Float = ((side == 1) ? FlxG.width - (hintSize * 4) : hintSize * 2) + Math.cos(hintsAngles[j]) * hintsZoneRadius;
						var cy:Float = (FlxG.height - (hintSize * 3.75)) + Math.sin(hintsAngles[j]) * hintsZoneRadius;
						registerDirButton(j, createFunkinCircleHint(cx, cy, hintSize, outlineThickness, activeColors[j]), dirIDs[j]);
					}
				}
				buttonLeft = directionButtons[0][0];
				buttonDown = directionButtons[1][0];
				buttonUp = directionButtons[2][0];
				buttonRight = directionButtons[3][0];

				addExtraHints(extraMode);

			default: // 0: FunkinHitboxControlSchemes.FourLanes (Hitbox)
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
		if (usesBakedCircleColors || arrowRGB == null || arrowRGB.length < 4)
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

	/**
	 * FourLanes hint (supports FunkinCrew/funkin radial lane + dual top/bottom linear gradient labels).
	 */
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
			// Exact FunkinHitbox.createHintLaneLabelGraphic: full-height graphic with top & bottom linear gradient bars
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
			// FunkinHitbox INVISIBLE_TILL_PRESS uses 0.01s transition with FlxEase.circInOut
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

	/**
	 * Exact port of FunkinHitbox.createHintLaneLabelGraphic (top & bottom linear gradient edge indicators).
	 */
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
			// Exact FunkinHitbox.createHintLaneGraphic radial fill (ratios [60, 255], alphas [0, 1])
			var matrix:Matrix = new Matrix();
			matrix.createGradientBox(Width, Height, 0, 0, 0);

			if (isLane || hbType == "No Gradient" && isLane)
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

	/**
	 * Exact port of FunkinHitbox.createHintTriangle & getTriangleVertices (DoubleThumbTriangle).
	 */
	private function createFunkinTriangleHint(X:Float, Y:Float, dir:Int, Width:Int, Height:Int, Color:Int):TouchButton
	{
		var inGame:Bool = isInPlayState();
		var vertices:Array<Float> = getTriangleVertices(Width, Height, dir);

		var shape:Shape = new Shape();
		var matrix:Matrix = new Matrix();
		matrix.createGradientBox(Width, Height, 0, 0, 0);
		shape.graphics.beginGradientFill(RADIAL, [0xFFFFFF, 0xFFFFFF], [0, 1], [60, 255], matrix, PAD, RGB, 0);
		if (!inGame)
			shape.graphics.lineStyle(2, 0xFFFFFF, 0.9);
		var indices:Array<Int> = [0, 1, 2];
		shape.graphics.drawTriangles(Vector.ofArray(vertices), Vector.ofArray(indices));
		shape.graphics.endFill();

		var bitmap:BitmapData = new BitmapData(Width, Height, true, 0);
		bitmap.draw(shape);

		var hint = new TouchButton(X, Y);
		hint.statusAlphas = [];
		hint.statusIndicatorType = NONE;
		hint.loadGraphic(FlxG.bitmap.add(bitmap));
		hint.polygon = vertices;

		hint.label = new FlxSprite();
		hint.label.makeGraphic(1, 1, FlxColor.TRANSPARENT);
		hint.label.alpha = 0.00001;
		hint.canChangeLabelAlpha = false;

		var restAlpha:Float = inGame ? 0.00001 : (0.35 * ClientPrefs.data.controlsAlpha);
		var pressAlpha:Float = Math.min(1.0, Math.max(0.3, ClientPrefs.data.controlsAlpha * 0.65));
		hint.alpha = (ClientPrefs.data.hitboxType == "Hidden" && inGame) ? 0.00001 : restAlpha;

		var alphaTween:FlxTween = null;
		hint.onDown.callback = function()
		{
			onButtonDown.dispatch(hint);
			if (ClientPrefs.data.hitboxType != "Hidden" || !inGame)
			{
				if (alphaTween != null) alphaTween.cancel();
				alphaTween = FlxTween.tween(hint, {alpha: pressAlpha}, 0.01, {ease: FlxEase.circInOut, onComplete: (_) -> alphaTween = null});
			}
		};
		hint.onOut.callback = hint.onUp.callback = function()
		{
			onButtonUp.dispatch(hint);
			if (ClientPrefs.data.hitboxType != "Hidden" || !inGame)
			{
				if (alphaTween != null) alphaTween.cancel();
				alphaTween = FlxTween.tween(hint, {alpha: restAlpha}, 0.01, {ease: FlxEase.circInOut, onComplete: (_) -> alphaTween = null});
			}
		};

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
	 * Exact vertex coordinates from FunkinHitbox.getTriangleVertices:
	 * 0=LEFT, 1=DOWN (inverted to apex-up), 2=UP (inverted to apex-down), 3=RIGHT.
	 */
	private static function getTriangleVertices(width:Int, height:Int, dir:Int):Array<Float>
	{
		return switch (dir)
		{
			case 0: // LEFT
				[0.0, 0.0, width * 1.0, height * 0.5, 0.0, height * 1.0];
			case 1: // DOWN (placed on bottom half -> apex at top center)
				[width * 0.5, 0.0, 0.0, height * 1.0, width * 1.0, height * 1.0];
			case 2: // UP (placed on top half -> apex at bottom center)
				[0.0, 0.0, width * 1.0, 0.0, width * 0.5, height * 1.0];
			case 3: // RIGHT
				[width * 1.0, 0.0, 0.0, height * 0.5, width * 1.0, height * 1.0];
			default:
				[0.0, 0.0, width * 1.0, height * 0.5, 0.0, height * 1.0];
		}
	}

	/**
	 * Exact port of FunkinHitbox DoubleThumbSquare lane/box hints.
	 */
	private function createFunkinSquareHint(X:Float, Y:Float, Width:Int, Height:Int, Color:Int):TouchButton
	{
		var inGame:Bool = isInPlayState();

		var shape:Shape = new Shape();
		var matrix:Matrix = new Matrix();
		matrix.createGradientBox(Width, Height, 0, 0, 0);
		shape.graphics.beginGradientFill(RADIAL, [0xFFFFFF, 0xFFFFFF], [0, 1], [60, 255], matrix, PAD, RGB, 0);
		if (!inGame)
			shape.graphics.lineStyle(2, 0xFFFFFF, 0.85);
		shape.graphics.drawRect(0, 0, Width, Height);
		shape.graphics.endFill();

		var bitmap:BitmapData = new BitmapData(Width, Height, true, 0);
		bitmap.draw(shape);

		var hint = new TouchButton(X, Y);
		hint.statusAlphas = [];
		hint.statusIndicatorType = NONE;
		hint.loadGraphic(FlxG.bitmap.add(bitmap));

		hint.label = new FlxSprite();
		hint.label.makeGraphic(1, 1, FlxColor.TRANSPARENT);
		hint.label.alpha = 0.00001;
		hint.canChangeLabelAlpha = false;

		var restAlpha:Float = inGame ? 0.00001 : (0.35 * ClientPrefs.data.controlsAlpha);
		var pressAlpha:Float = Math.min(1.0, Math.max(0.3, ClientPrefs.data.controlsAlpha * 0.65));
		hint.alpha = (ClientPrefs.data.hitboxType == "Hidden" && inGame) ? 0.00001 : restAlpha;

		var alphaTween:FlxTween = null;
		hint.onDown.callback = function()
		{
			onButtonDown.dispatch(hint);
			if (ClientPrefs.data.hitboxType != "Hidden" || !inGame)
			{
				if (alphaTween != null) alphaTween.cancel();
				alphaTween = FlxTween.tween(hint, {alpha: pressAlpha}, 0.01, {ease: FlxEase.circInOut, onComplete: (_) -> alphaTween = null});
			}
		};
		hint.onOut.callback = hint.onUp.callback = function()
		{
			onButtonUp.dispatch(hint);
			if (ClientPrefs.data.hitboxType != "Hidden" || !inGame)
			{
				if (alphaTween != null) alphaTween.cancel();
				alphaTween = FlxTween.tween(hint, {alpha: restAlpha}, 0.01, {ease: FlxEase.circInOut, onComplete: (_) -> alphaTween = null});
			}
		};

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
	 * Exact port of FunkinHitbox.createHintCircle & createHintCircleGraphic (DoubleThumbDPad).
	 * Uses VISIBLE_TILL_PRESS [0.4, 0.2, 0.08], circular radius hit-test, and limitToBounds = false.
	 */
	private function createFunkinCircleHint(X:Float, Y:Float, Radius:Float, OutlineThickness:Int, BaseColorInt:Int):TouchButton
	{
		var baseCol:FlxColor = BaseColorInt;
		var brightCol:FlxColor = baseCol;
		brightCol.brightness += 0.6;
		if (baseCol.brightness >= 0.75)
			baseCol.alphaFloat -= baseCol.brightness * 0.35;

		var shape:Shape = new Shape();
		shape.graphics.beginFill(baseCol.rgb, baseCol.alphaFloat);
		shape.graphics.lineStyle(OutlineThickness, brightCol.rgb, brightCol.alphaFloat);
		shape.graphics.drawCircle(Radius, Radius, Radius);
		shape.graphics.endFill();

		var matrix:Matrix = new Matrix();
		matrix.translate(OutlineThickness, OutlineThickness);

		var bmpSize:Int = Math.floor((Radius + OutlineThickness) * 2);
		var bitmap:BitmapData = new BitmapData(bmpSize, bmpSize, true, 0);
		bitmap.draw(shape, matrix, null, null, null, true);

		var hint = new TouchButton(X, Y);
		hint.statusAlphas = [];
		hint.statusIndicatorType = NONE;
		hint.loadGraphic(FlxG.bitmap.add(bitmap));
		hint.limitToBounds = false;
		hint.radius = Radius;

		hint.label = new FlxSprite();
		hint.label.makeGraphic(1, 1, FlxColor.TRANSPARENT);
		hint.label.alpha = 0.00001;
		hint.canChangeLabelAlpha = false;

		// VISIBLE_TILL_PRESS: idle = 0.4 * scale, pressed = 0.2 * scale, duration = 0.08s
		var alphaScale:Float = FlxMath.bound(ClientPrefs.data.controlsAlpha / 0.6, 0.15, 1.6);
		var idleAlpha:Float = FlxMath.bound(0.4 * alphaScale, 0.05, 1.0);
		var pressedAlpha:Float = FlxMath.bound(0.2 * alphaScale, 0.02, 0.85);
		hint.alpha = idleAlpha;

		var alphaTween:FlxTween = null;
		hint.onDown.callback = function()
		{
			onButtonDown.dispatch(hint);
			if (alphaTween != null) alphaTween.cancel();
			alphaTween = FlxTween.tween(hint, {alpha: pressedAlpha}, 0.08, {ease: FlxEase.circInOut, onComplete: (_) -> alphaTween = null});
		};
		hint.onOut.callback = hint.onUp.callback = function()
		{
			onButtonUp.dispatch(hint);
			if (alphaTween != null) alphaTween.cancel();
			alphaTween = FlxTween.tween(hint, {alpha: idleAlpha}, 0.08, {ease: FlxEase.circInOut, onComplete: (_) -> alphaTween = null});
		};

		hint.immovable = hint.multiTouch = true;
		hint.solid = hint.moves = false;
		hint.antialiasing = ClientPrefs.data.antialiasing;
		hint.color = FlxColor.WHITE;
		#if FLX_DEBUG
		hint.ignoreDrawDebug = true;
		#end
		return hint;
	}

	/**
	 * FunkinHitboxControlSchemes.Arrows (V-Slice) hint using FunkinHint.follow vertical & outer sizing
	 * (height = strum.height * 8, y = strum.y - 220, plus clean dual-tap chord bridge).
	 */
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
			// FunkinHitboxControlSchemes.Arrows showcase preview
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
	 * Follows playerStrums using FunkinCrew/funkin FunkinHint.follow vertical metrics:
	 *   height = strum.height * 8 + (isPixel ? 118 : 0)
	 *   y      = (strum.y - 220) - (isPixel ? 57.65 : 0)
	 *   outerX = strum.width * ((1.35 - 1) / 2) * 2 = strum.width * 0.35 (+ 43.265 on pixel)
	 * while keeping a centered dual-hit chord bridge between Left/Down and Up/Right.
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
