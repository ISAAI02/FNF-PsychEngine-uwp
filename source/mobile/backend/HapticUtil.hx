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
static double g_leftMotor = 0.0;
static double g_rightMotor = 0.0;
static double g_leftTrigger = 0.0;
static double g_rightTrigger = 0.0;
static DWORD g_totalMs = 0;
static DWORD g_onMs = 0;
static DWORD g_offMs = 0;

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

static void HapticWorkerLoop()
{
	RoInitialize(RO_INIT_MULTITHREADED);
	uint64_t seenSeq = 0;
	bool motorsActive = false;

	while (true) {
		EnterCriticalSection(&g_cs);
		while (g_cmdSeq == seenSeq) {
			SleepConditionVariableCS(&g_cv, &g_cs, INFINITE);
		}
		seenSeq = g_cmdSeq;
		const double lm = g_leftMotor;
		const double rm = g_rightMotor;
		const double lt = g_leftTrigger;
		const double rt = g_rightTrigger;
		const DWORD totalMs = g_totalMs;
		const DWORD onMs = g_onMs;
		const DWORD offMs = g_offMs;
		LeaveCriticalSection(&g_cs);

		if (totalMs == 0 || (lm <= 0.001 && rm <= 0.001 && lt <= 0.001 && rt <= 0.001)) {
			if (motorsActive) {
				ApplyToAllGamepads(0.0, 0.0, 0.0, 0.0);
				motorsActive = false;
			}
			continue;
		}

		const ULONGLONG startTick = GetTickCount64();
		const ULONGLONG endTick = startTick + (ULONGLONG)totalMs;

		if (offMs == 0 || onMs >= totalMs) {
			ApplyToAllGamepads(lm, rm, lt, rt);
			motorsActive = true;

			EnterCriticalSection(&g_cs);
			while (g_cmdSeq == seenSeq) {
				const ULONGLONG now = GetTickCount64();
				if (now >= endTick) break;
				SleepConditionVariableCS(&g_cv, &g_cs, (DWORD)(endTick - now));
			}
			const bool interrupted = (g_cmdSeq != seenSeq);
			LeaveCriticalSection(&g_cs);

			if (!interrupted) {
				ApplyToAllGamepads(0.0, 0.0, 0.0, 0.0);
				motorsActive = false;
			}
		} else {
			bool phaseOn = true;
			bool interrupted = false;
			while (!interrupted) {
				const ULONGLONG now = GetTickCount64();
				if (now >= endTick) break;

				if (phaseOn) {
					ApplyToAllGamepads(lm, rm, lt, rt);
					motorsActive = true;
				} else {
					ApplyToAllGamepads(0.0, 0.0, 0.0, 0.0);
					motorsActive = false;
				}

				const DWORD stepBudget = phaseOn ? onMs : offMs;
				const ULONGLONG remTotal = endTick - now;
				const DWORD stepWait = (remTotal < (ULONGLONG)stepBudget) ? (DWORD)remTotal : stepBudget;
				const ULONGLONG stepEnd = now + (ULONGLONG)stepWait;

				EnterCriticalSection(&g_cs);
				while (g_cmdSeq == seenSeq) {
					const ULONGLONG cur = GetTickCount64();
					if (cur >= stepEnd) break;
					SleepConditionVariableCS(&g_cv, &g_cs, (DWORD)(stepEnd - cur));
				}
				interrupted = (g_cmdSeq != seenSeq);
				LeaveCriticalSection(&g_cs);
				phaseOn = !phaseOn;
			}

			if (!interrupted && motorsActive) {
				ApplyToAllGamepads(0.0, 0.0, 0.0, 0.0);
				motorsActive = false;
			}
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

static void TriggerVibration(double periodSec, double durationSec, double amplitude, double sharpness)
{
	EnsureInitialized();

	double amp = Clamp01(amplitude);
	double sharp = Clamp01(sharpness);
	if (amp <= 0.001 || durationSec <= 0.0) {
		return;
	}

	double rawMs = durationSec * 1000.0;
	DWORD totalMs = 0;
	if (rawMs < 14.0) {
		// Short mobile LRA pulses (8-10ms note/menu ticks) need ~28ms for Xbox physical motors to spin up cleanly
		totalMs = 28;
		if (rawMs < 9.0) {
			amp *= 0.85;
		}
	} else if (rawMs < 32.0) {
		totalMs = 32;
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

	// Map (amplitude, sharpness) across Xbox Series X|S 4-motor haptic layout:
	// - LeftMotor (heavy low-freq grip weight): stronger on low sharpness (misses, explosions, Game Over)
	// - RightMotor (crisp high-freq grip weight): crisp tactile pulse on note hits and confirms
	// - LeftTrigger / RightTrigger (fast impulse trigger micro-motors): responsive finger feedback on sharp hits
	const double leftMotor  = Clamp01(amp * (1.0 - 0.62 * sharp));
	const double rightMotor = Clamp01(amp * (0.48 + 0.52 * sharp));
	const double trigMotor  = Clamp01(amp * (0.12 + 0.26 * sharp));

	EnterCriticalSection(&g_cs);
	g_leftMotor = leftMotor;
	g_rightMotor = rightMotor;
	g_leftTrigger = trigMotor;
	g_rightTrigger = trigMotor;
	g_totalMs = totalMs;
	g_onMs = onMs;
	g_offMs = offMs;
	g_cmdSeq++;
	LeaveCriticalSection(&g_cs);
	WakeConditionVariable(&g_cv);
}

static void StopVibration(bool syncImmediate)
{
	if (g_workerStarted.load()) {
		EnterCriticalSection(&g_cs);
		g_leftMotor = 0.0;
		g_rightMotor = 0.0;
		g_leftTrigger = 0.0;
		g_rightTrigger = 0.0;
		g_totalMs = 0;
		g_onMs = 0;
		g_offMs = 0;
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

	public static inline var DEFAULT_NOTE_HIT_DURATION:Float = 0.01;
	public static inline var DEFAULT_NOTE_HIT_AMPLITUDE:Float = 0.25;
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
		psych_uwp_haptics::TriggerVibration(period, duration, amplitude, sharpness);
	')
	static function winrtTriggerVibration(period:Float, duration:Float, amplitude:Float, sharpness:Float):Void {}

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

		var rawIntensity:Float = (ClientPrefs.data != null) ? ClientPrefs.data.hapticsIntensity : 1.0;
		if (ignoreModeFilter && rawIntensity <= 0.0)
			rawIntensity = 1.0;

		var intensity:Float = FlxMath.bound(rawIntensity, 0.0, 1.0);
		var amplitudeValue:Float = FlxMath.bound(amplitude * intensity, 0.0, MAX_VIBRATION_AMPLITUDE);
		if (amplitudeValue <= 0.0 || duration <= 0.0)
			return;

		var sharpValue:Float = FlxMath.bound(sharpness, 0.0, 1.0);

		#if winrt
		winrtTriggerVibration(period, duration, amplitudeValue, sharpValue);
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
			var stackedAmplitude:Float = FlxMath.bound(DEFAULT_NOTE_HIT_AMPLITUDE * 2.5 * _queuedNoteHits, 0.0, MAX_VIBRATION_AMPLITUDE);
			_queuedNoteHits = 0;
			_holdTimer = 0.035;
			vibrate(0.0, DEFAULT_NOTE_HIT_DURATION, stackedAmplitude, DEFAULT_NOTE_HIT_SHARPNESS, true);
		}
		else if (holdingSustain)
		{
			_holdTimer -= elapsed;
			if (_holdTimer <= 0.0)
			{
				_holdTimer = 0.04;
				vibrate(0.0, 0.008, 0.2, 0.4, true);
			}
		}
		else
		{
			_holdTimer = 0.0;
		}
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
		vibrate(0.0, 0.045, 0.45, 0.2, false);
	}

	public static inline function vibrateCountdown(isGo:Bool):Void
	{
		if (isGo)
			vibrate(0.0, 0.08, 0.75, 0.8, false);
		else
			vibrate(0.0, 0.03, 0.35, 0.6, false);
	}

	public static inline function vibrateMenuTick():Void
	{
		vibrate(0.0, 0.008, 0.2, 0.8, false);
	}

	public static inline function vibrateMenuConfirm():Void
	{
		vibrate(0.0, 0.025, 0.5, 0.85, false);
	}

	public static inline function vibrateGameOver(forceWhenEnabled:Bool = false):Void
	{
		vibrate(DEFAULT_VIBRATION_PERIOD, DEFAULT_VIBRATION_DURATION, 0.85, DEFAULT_VIBRATION_SHARPNESS, false, forceWhenEnabled);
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

		var amp:Float = (amplitude != null) ? FlxMath.bound(amplitude, 0.0, 1.0) : 0.85;

		#if (FEATURE_HAPTICS || winrt)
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
