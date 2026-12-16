package mobile.backend;

import flixel.math.FlxMath;
import flixel.tweens.FlxTween;
import backend.ClientPrefs;
#if FEATURE_HAPTICS
import extension.haptics.Haptic;
#end

/**
 * Haptic feedback utility modeled on official FNF Mobile (V-Slice) HapticUtil & NoteVibrationsHandler,
 * with native 4-motor Windows::Gaming::Input::Gamepad vibration support for Xbox Series X|S & UWP.
 */
#if winrt
@:cppFileCode('
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <Windows.h>
#include <roapi.h>
#include <thread>
#include <atomic>
#include <stdint.h>
#include <math.h>

namespace psych_uwp_haptics {

static INIT_ONCE g_once = INIT_ONCE_STATIC_INIT;
static CRITICAL_SECTION g_cs;
static CONDITION_VARIABLE g_cv;
static std::atomic<bool> g_workerStarted(false);

static uint64_t g_cmdSeq = 0;

struct HapticChannel {
	bool active = false;
	double m1 = 0.0;
	double m2 = 0.0;
	ULONGLONG endTick = 0;
	ULONGLONG nextToggleTick = 0;
	DWORD onMs = 0;
	DWORD offMs = 0;
	bool phaseOn = false;
};

static HapticChannel g_trigChan;
static HapticChannel g_gripChan;

static inline double Clamp01(double v)
{
	if (v < 0.0) return 0.0;
	if (v > 1.0) return 1.0;
	return v;
}

static BOOL CALLBACK InitSyncOnce(PINIT_ONCE, PVOID, PVOID*)
{
	InitializeCriticalSection(&g_cs);
	InitializeConditionVariable(&g_cv);
	return TRUE;
}

static void ApplyToAllGamepads(double leftM, double rightM, double leftT, double rightT)
{
	try {
		auto pads = Windows::Gaming::Input::Gamepad::Gamepads;
		if (pads != nullptr) {
			const unsigned int count = pads->Size;
			if (count > 0) {
				Windows::Gaming::Input::GamepadVibration vib = {};
				vib.LeftMotor = Clamp01(leftM);
				vib.RightMotor = Clamp01(rightM);
				vib.LeftTrigger = Clamp01(leftT);
				vib.RightTrigger = Clamp01(rightT);
				for (unsigned int i = 0; i < count; ++i) {
					try {
						auto pad = pads->GetAt(i);
						if (pad != nullptr) {
							pad->Vibration = vib;
						}
					} catch (...) {}
				}
			}
		}
	} catch (...) {}
}

static void EvaluateChannel(HapticChannel& ch, ULONGLONG now, double& out1, double& out2, ULONGLONG& outNextWake)
{
	if (!ch.active) {
		out1 = 0.0;
		out2 = 0.0;
		return;
	}
	if (now >= ch.endTick) {
		ch.active = false;
		ch.m1 = 0.0;
		ch.m2 = 0.0;
		out1 = 0.0;
		out2 = 0.0;
		return;
	}

	if (ch.offMs > 0) {
		while (now >= ch.nextToggleTick) {
			ch.phaseOn = !ch.phaseOn;
			ch.nextToggleTick += (ULONGLONG)(ch.phaseOn ? ch.onMs : ch.offMs);
		}
		if (ch.phaseOn) {
			out1 = ch.m1;
			out2 = ch.m2;
		} else {
			out1 = 0.0;
			out2 = 0.0;
		}
		ULONGLONG stepWake = (ch.nextToggleTick < ch.endTick) ? ch.nextToggleTick : ch.endTick;
		if (stepWake < outNextWake) outNextWake = stepWake;
	} else {
		out1 = ch.m1;
		out2 = ch.m2;
		if (ch.endTick < outNextWake) outNextWake = ch.endTick;
	}
}

static void HapticWorkerLoop()
{
	RoInitialize(RO_INIT_MULTITHREADED);
	double curLM = 0.0, curRM = 0.0, curLT = 0.0, curRT = 0.0;

	while (true) {
		double wantLM = 0.0, wantRM = 0.0, wantLT = 0.0, wantRT = 0.0;
		DWORD waitMs = INFINITE;
		uint64_t evalSeq = 0;

		EnterCriticalSection(&g_cs);
		for (;;) {
			evalSeq = g_cmdSeq;
			const ULONGLONG now = GetTickCount64();
			ULONGLONG nextWake = 0xFFFFFFFFFFFFFFFFULL;
			EvaluateChannel(g_gripChan, now, wantLM, wantRM, nextWake);
			EvaluateChannel(g_trigChan, now, wantLT, wantRT, nextWake);

			if (fabs(wantLM - curLM) > 0.0005 || fabs(wantRM - curRM) > 0.0005 ||
			    fabs(wantLT - curLT) > 0.0005 || fabs(wantRT - curRT) > 0.0005) {
				if (g_gripChan.active || g_trigChan.active) {
					waitMs = (nextWake > now && nextWake != 0xFFFFFFFFFFFFFFFFULL) ? (DWORD)(nextWake - now) : 0;
				} else {
					waitMs = INFINITE;
				}
				break;
			}

			if (!g_gripChan.active && !g_trigChan.active) {
				SleepConditionVariableCS(&g_cv, &g_cs, INFINITE);
			} else {
				DWORD sleepMs = (nextWake > now && nextWake != 0xFFFFFFFFFFFFFFFFULL) ? (DWORD)(nextWake - now) : 1;
				SleepConditionVariableCS(&g_cv, &g_cs, sleepMs);
			}
		}
		LeaveCriticalSection(&g_cs);

		ApplyToAllGamepads(wantLM, wantRM, wantLT, wantRT);
		curLM = wantLM;
		curRM = wantRM;
		curLT = wantLT;
		curRT = wantRT;

		if (waitMs != INFINITE && waitMs > 0) {
			EnterCriticalSection(&g_cs);
			if (g_cmdSeq == evalSeq && (g_gripChan.active || g_trigChan.active)) {
				SleepConditionVariableCS(&g_cv, &g_cs, waitMs);
			}
			LeaveCriticalSection(&g_cs);
		}
	}
}

static void EnsureInitialized()
{
	InitOnceExecuteOnce(&g_once, InitSyncOnce, nullptr, nullptr);
	bool expected = false;
	if (g_workerStarted.compare_exchange_strong(expected, true)) {
		try {
			std::thread t(HapticWorkerLoop);
			t.detach();
		} catch (...) {
			g_workerStarted.store(false);
		}
	}
}

static void ConfigureChannelLocked(HapticChannel& ch, double periodSec, double durationSec, double m1, double m2, DWORD minShortMs, DWORD minMedMs)
{
	double rawMs = durationSec * 1000.0;
	DWORD totalMs = 0;
	if (rawMs < 14.0) {
		totalMs = minShortMs;
	} else if (rawMs < (double)minMedMs) {
		totalMs = minMedMs;
	} else if (rawMs > 10000.0) {
		totalMs = 10000;
	} else {
		totalMs = (DWORD)(rawMs + 0.5);
	}

	DWORD onMs = totalMs;
	DWORD offMs = 0;
	if (periodSec > 0.001) {
		double halfMs = (periodSec * 1000.0) * 0.5;
		DWORD pOn = (halfMs < 35.0) ? 35 : (DWORD)(halfMs + 0.5);
		DWORD pOff = (halfMs < 25.0) ? 25 : (DWORD)(halfMs + 0.5);
		if (pOn < totalMs) {
			onMs = pOn;
			offMs = pOff;
		}
	}

	const ULONGLONG now = GetTickCount64();
	ch.active = true;
	ch.m1 = Clamp01(m1);
	ch.m2 = Clamp01(m2);
	ch.endTick = now + (ULONGLONG)totalMs;
	ch.onMs = onMs;
	ch.offMs = offMs;
	ch.phaseOn = true;
	ch.nextToggleTick = (offMs > 0) ? (now + (ULONGLONG)onMs) : ch.endTick;
}

static void TriggerTriggerVibration(double periodSec, double durationSec, double amplitude, double sharpness)
{
	EnsureInitialized();

	double amp = Clamp01(amplitude);
	double sharp = Clamp01(sharpness);
	if (amp <= 0.001 || durationSec <= 0.0) {
		return;
	}
	const double trigAmp = Clamp01(amp * (0.90 + 0.15 * sharp));

	EnterCriticalSection(&g_cs);
	ConfigureChannelLocked(g_trigChan, periodSec, durationSec, trigAmp, trigAmp, 45, 48);
	g_cmdSeq++;
	LeaveCriticalSection(&g_cs);
	WakeConditionVariable(&g_cv);
}

static void TriggerGripVibration(double periodSec, double durationSec, double amplitude, double sharpness)
{
	EnsureInitialized();

	double amp = Clamp01(amplitude);
	double sharp = Clamp01(sharpness);
	if (amp <= 0.001 || durationSec <= 0.0) {
		return;
	}
	const double leftMotor = Clamp01(amp);
	const double rightMotor = Clamp01(amp * (0.85 + 0.15 * sharp));

	EnterCriticalSection(&g_cs);
	ConfigureChannelLocked(g_gripChan, periodSec, durationSec, leftMotor, rightMotor, 28, 32);
	g_cmdSeq++;
	LeaveCriticalSection(&g_cs);
	WakeConditionVariable(&g_cv);
}

static void StopVibration(bool syncImmediate)
{
	if (g_workerStarted.load()) {
		EnterCriticalSection(&g_cs);
		g_trigChan.active = false;
		g_trigChan.m1 = 0.0;
		g_trigChan.m2 = 0.0;
		g_gripChan.active = false;
		g_gripChan.m1 = 0.0;
		g_gripChan.m2 = 0.0;
		g_cmdSeq++;
		LeaveCriticalSection(&g_cs);
		WakeConditionVariable(&g_cv);
	}
	if (syncImmediate) {
		ApplyToAllGamepads(0.0, 0.0, 0.0, 0.0);
	}
}

} // namespace psych_uwp_haptics
')
#end
class HapticUtil
{
	public static inline var DEFAULT_VIBRATION_PERIOD:Float = 0.1;
	public static inline var DEFAULT_VIBRATION_DURATION:Float = 0.5;
	public static inline var DEFAULT_VIBRATION_AMPLITUDE:Float = 0.5;
	public static inline var DEFAULT_VIBRATION_SHARPNESS:Float = 0.5;
	public static inline var MAX_VIBRATION_AMPLITUDE:Float = 1.0;

	public static inline var DEFAULT_NOTE_HIT_DURATION:Float = 0.048;
	public static inline var DEFAULT_NOTE_HIT_AMPLITUDE:Float = 0.95;
	public static inline var DEFAULT_NOTE_HIT_SHARPNESS:Float = 1.0;

	public static var amplitudeTween:FlxTween = null;

	static var _queuedNoteHits:Int = 0;
	static var _holdTimer:Float = 0.0;
	static var _initialized:Bool = false;

	public static var hapticsAvailable(get, never):Bool;

	static function get_hapticsAvailable():Bool
	{
		#if (FEATURE_HAPTICS || winrt)
		if (ClientPrefs.data != null && ClientPrefs.data.hapticsMode != 'None' && ClientPrefs.data.hapticsIntensity > 0.0)
			return true;
		#end
		return false;
	}

	#if winrt
	@:functionCode('
		psych_uwp_haptics::EnsureInitialized();
	')
	static function winrtInitHaptics():Void {}

	@:functionCode('
		psych_uwp_haptics::TriggerTriggerVibration(period, duration, amplitude, sharpness);
	')
	static function winrtTriggerTriggers(period:Float, duration:Float, amplitude:Float, sharpness:Float):Void {}

	@:functionCode('
		psych_uwp_haptics::TriggerGripVibration(period, duration, amplitude, sharpness);
	')
	static function winrtTriggerGrips(period:Float, duration:Float, amplitude:Float, sharpness:Float):Void {}

	@:functionCode('
		psych_uwp_haptics::StopVibration(syncImmediate);
	')
	static function winrtStopVibration(syncImmediate:Bool):Void {}
	#end

	public static function init():Void
	{
		#if winrt
		if (!_initialized)
		{
			winrtInitHaptics();
			_initialized = true;
		}
		#elseif FEATURE_HAPTICS
		if (!_initialized)
		{
			try
			{
				Haptic.initialize();
				_initialized = true;
			}
			catch (e:Dynamic)
			{
				trace('[HapticUtil] Failed to initialize haptics: $e');
			}
		}
		#end
	}

	public static function stop(syncImmediate:Bool = false):Void
	{
		_queuedNoteHits = 0;
		_holdTimer = 0.0;
		if (amplitudeTween != null)
		{
			amplitudeTween.cancel();
			amplitudeTween = null;
		}
		#if winrt
		winrtStopVibration(syncImmediate);
		#end
	}

	/**
	 * Triggers a one-shot or patterned haptic vibration scaled by ClientPrefs.data.hapticsIntensity (0.0 to 1.0).
	 */
	public static function vibrate(period:Float = 0.0, duration:Float = 0.1, amplitude:Float = 0.5, sharpness:Float = 0.5, notesOnlyCompatible:Bool = false, ignoreModeFilter:Bool = false):Void
	{
		#if (FEATURE_HAPTICS || winrt)
		if (!ignoreModeFilter)
		{
			if (!hapticsAvailable)
				return;

			if (ClientPrefs.data != null && ClientPrefs.data.hapticsMode == 'Notes Only' && !notesOnlyCompatible)
				return;
		}

		if (!_initialized)
			init();

		var rawIntensity:Float = (ClientPrefs.data != null) ? ClientPrefs.data.hapticsIntensity : 0.75;
		if (ignoreModeFilter && rawIntensity <= 0.0)
			rawIntensity = 1.0;

		var intensity:Float = FlxMath.bound(rawIntensity, 0.0, 1.0);
		var amplitudeValue:Float = FlxMath.bound(amplitude * intensity, 0.0, MAX_VIBRATION_AMPLITUDE);
		if (amplitudeValue <= 0.0 || duration <= 0.0)
			return;

		var sharpValue:Float = FlxMath.bound(sharpness, 0.0, 1.0);

		#if winrt
		winrtTriggerTriggers(period, duration, amplitudeValue, sharpValue);
		#elseif FEATURE_HAPTICS
		try
		{
			if (period > 0.0)
			{
				var durations:Array<Float> = [];
				var amplitudes:Array<Float> = [];
				var sharpnesses:Array<Float> = [];

				var durationPeriod:Float = period / 2.0;
				if (durationPeriod <= 0.001)
					durationPeriod = 0.001;

				var steps:Int = Math.ceil(duration / durationPeriod);
				for (i in 0...steps)
				{
					durations.push(durationPeriod);
					amplitudes.push(amplitudeValue);
					sharpnesses.push(sharpValue);
				}

				Haptic.vibratePattern(durations, amplitudes, sharpnesses);
			}
			else
			{
				Haptic.vibrateOneShot(duration, amplitudeValue, sharpValue);
			}
		}
		catch (e:Dynamic) {}
		#end
		#end
	}

	/**
	 * Queues a note hit for this frame so simultaneous chord hits stack amplitude like V-Slice Mobile.
	 */
	public static inline function registerNoteHit():Void
	{
		_queuedNoteHits++;
	}

	/**
	 * Flushes queued note hits once per frame and handles subtle sustain-tail hold feedback.
	 */
	public static function flushNoteHits(elapsed:Float, holdingSustain:Bool = false):Void
	{
		if (_queuedNoteHits > 0)
		{
			var stackedAmplitude:Float = FlxMath.bound(0.95 + 0.05 * (_queuedNoteHits - 1), 0.0, MAX_VIBRATION_AMPLITUDE);
			_queuedNoteHits = 0;
			_holdTimer = 0.045;
			vibrate(0.0, DEFAULT_NOTE_HIT_DURATION, stackedAmplitude, DEFAULT_NOTE_HIT_SHARPNESS, true);
		}
		else if (holdingSustain)
		{
			_holdTimer -= elapsed;
			if (_holdTimer <= 0.0)
			{
				_holdTimer = 0.045;
				vibrate(0.0, 0.032, 0.55, 0.75, true);
			}
		}
		else
		{
			_holdTimer = 0.0;
		}
	}

	/**
	 * Previews the exact single-note LT/RT trigger hit feel using the current hapticsIntensity (even if hapticsMode is None).
	 */
	public static function vibrateNoteHitPreview():Void
	{
		#if (FEATURE_HAPTICS || winrt)
		if (ClientPrefs.data != null && ClientPrefs.data.hapticsIntensity <= 0.0)
			return;
		vibrate(0.0, DEFAULT_NOTE_HIT_DURATION, DEFAULT_NOTE_HIT_AMPLITUDE, DEFAULT_NOTE_HIT_SHARPNESS, true, true);
		#end
	}

	public static inline function resetNoteHits():Void
	{
		_queuedNoteHits = 0;
		_holdTimer = 0.0;
		#if winrt
		winrtStopVibration(false);
		#end
	}

	public static inline function vibrateMiss():Void
	{
		vibrate(0.0, 0.06, 0.75, 0.45, false);
	}

	public static inline function vibrateCountdown(isGo:Bool):Void
	{
		if (isGo)
			vibrate(0.0, 0.09, 0.95, 0.9, false);
		else
			vibrate(0.0, 0.04, 0.55, 0.75, false);
	}

	public static inline function vibrateMenuTick():Void
	{
		vibrate(0.0, 0.012, 0.38, 0.85, false);
	}

	public static inline function vibrateMenuConfirm():Void
	{
		vibrate(0.0, 0.035, 0.72, 0.9, false);
	}

	/**
	 * Triggers a vibration on the bottom grip motors (LeftMotor / RightMotor) on Xbox UWP,
	 * running independently of the LT/RT trigger haptics channel.
	 */
	public static function vibrateGrip(period:Float = 0.0, duration:Float = 0.1, amplitude:Float = 0.85, sharpness:Float = 0.5, ignoreModeFilter:Bool = true, forceMinIntensity:Bool = false):Void
	{
		#if winrt
		if (!ignoreModeFilter && !hapticsAvailable)
			return;

		if (!_initialized)
			init();

		var rawIntensity:Float = (ClientPrefs.data != null) ? ClientPrefs.data.gripVibrationIntensity : 1.0;
		if (forceMinIntensity && rawIntensity <= 0.0)
			rawIntensity = 1.0;

		var intensity:Float = FlxMath.bound(rawIntensity, 0.0, 1.0);
		var amplitudeValue:Float = FlxMath.bound(amplitude * intensity, 0.0, MAX_VIBRATION_AMPLITUDE);
		if (amplitudeValue <= 0.0 || duration <= 0.0)
			return;

		var sharpValue:Float = FlxMath.bound(sharpness, 0.0, 1.0);
		winrtTriggerGrips(period, duration, amplitudeValue, sharpValue);
		#elseif FEATURE_HAPTICS
		vibrate(period, duration, amplitude, sharpness, true, ignoreModeFilter);
		#end
	}

	public static inline function vibrateGameOver(forceWhenEnabled:Bool = false):Void
	{
		vibrateGrip(DEFAULT_VIBRATION_PERIOD, DEFAULT_VIBRATION_DURATION, 1.0, 0.5, forceWhenEnabled, forceWhenEnabled);
	}

	/**
	 * Script-friendly `vibrate` handler supporting:
	 * - `vibrate(500)` (ms)
	 * - `vibrate(0.5)` (seconds)
	 * - `vibrate(0, 500)` (Lime period, duration order)
	 * - `vibrate(500, 100)` (duration, period order)
	 * - `vibrate()` (default 100ms pulse)
	 */
	public static function vibrateLegacy(?arg1:Null<Float>, ?arg2:Null<Float>, ?amplitude:Null<Float>):Void
	{
		var durMs:Float = (arg1 != null) ? arg1 : 100.0;
		var perMs:Float = (arg2 != null) ? arg2 : 0.0;

		// Support Lime-style vibrate(0, 500) where arg1 is period=0 and arg2 is duration
		if (durMs <= 0.0 && perMs > 0.0)
		{
			durMs = perMs;
			perMs = 0.0;
		}

		if (durMs <= 0.0)
			return;

		// Convert fractional seconds (e.g. 0.25) to milliseconds
		if (durMs > 0.0 && durMs < 5.0 && Math.floor(durMs) != durMs)
			durMs *= 1000.0;
		if (perMs > 0.0 && perMs < 5.0 && Math.floor(perMs) != perMs)
			perMs *= 1000.0;

		var amp:Float = (amplitude != null) ? FlxMath.bound(amplitude, 0.0, 1.0) : 1.0;

		#if winrt
		vibrateGrip(perMs / 1000.0, durMs / 1000.0, amp, 0.5, true, false);
		return;
		#elseif FEATURE_HAPTICS
		if (hapticsAvailable)
		{
			vibrate(perMs / 1000.0, durMs / 1000.0, amp, 0.8, true);
			return;
		}
		#end

		try
		{
			lime.ui.Haptic.vibrate(Std.int(Math.max(0.0, perMs)), Std.int(Math.max(1.0, durMs)));
		}
		catch (e:Dynamic) {}
	}

	public static function increasingVibrate(startAmplitude:Float, targetAmplitude:Float, tweenDuration:Float = 1.0):Void
	{
		#if (FEATURE_HAPTICS || winrt)
		if (!hapticsAvailable)
			return;

		if (amplitudeTween != null)
			amplitudeTween.cancel();

		amplitudeTween = FlxTween.num(startAmplitude, targetAmplitude, tweenDuration, {
			onComplete: (_) ->
			{
				vibrate(DEFAULT_VIBRATION_PERIOD, DEFAULT_VIBRATION_DURATION, targetAmplitude * 2.0, DEFAULT_VIBRATION_SHARPNESS, false);
				amplitudeTween = null;
			}
		}, (currentAmplitude:Float) ->
		{
			vibrate(0.0, DEFAULT_VIBRATION_DURATION / 10.0, currentAmplitude, DEFAULT_VIBRATION_SHARPNESS, false);
		});
		#end
	}
}
