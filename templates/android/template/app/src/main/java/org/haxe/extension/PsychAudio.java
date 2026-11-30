package org.haxe.extension;

import android.app.Activity;
import android.content.Context;
import android.hardware.input.InputManager;
import android.media.AudioDeviceCallback;
import android.media.AudioDeviceInfo;
import android.media.AudioManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.view.InputDevice;
import android.view.KeyEvent;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;

/**
 * Native Android Low-Latency Audio, Headphone & Gamepad Connection Tracker for Psych Engine Mobile.
 * - Detects Bluetooth A2DP / BLE / SCO for automatic Bluetooth Delay compensation.
 * - Detects Bluetooth, Wired (3.5mm), and USB-C headphones + Bluetooth/USB Gamepads with exact product names
 *   and queues connect/disconnect events for Psych Engine's right-side achievement-style notifications.
 */
public class PsychAudio {
	// External Headphone AudioDeviceInfo types
	private static final int TYPE_WIRED_HEADSET = 3;
	private static final int TYPE_WIRED_HEADPHONES = 4;
	private static final int TYPE_BLUETOOTH_SCO = 7;
	private static final int TYPE_BLUETOOTH_A2DP = 8;
	private static final int TYPE_USB_DEVICE = 11;
	private static final int TYPE_USB_ACCESSORY = 12;
	private static final int TYPE_USB_HEADSET = 22;
	private static final int TYPE_HEARING_AID = 23;
	private static final int TYPE_BLE_HEADSET = 26;
	private static final int TYPE_BLE_SPEAKER = 27;
	private static final int TYPE_BLE_BROADCAST = 30;

	private static volatile boolean initialized = false;
	private static volatile boolean bluetoothConnected = false;
	private static volatile boolean isBleAudio = false;
	private static volatile String activeDeviceName = "";
	private static volatile int nativeSampleRate = 48000;
	private static volatile int nativeBufferSize = 192;

	private static AudioManager audioManager = null;
	private static InputManager inputManager = null;
	private static Method getOutputLatencyMethod = null;
	private static boolean latencyMethodChecked = false;

	private static final Object eventLock = new Object();
	private static final ArrayList<String> pendingEvents = new ArrayList<String>();
	private static final Set<String> activeHeadphoneNames = new HashSet<String>();
	private static final Map<Integer, String> activeControllers = new HashMap<Integer, String>();

	public static void init() {
		if (initialized) {
			refreshBluetoothState();
			return;
		}

		try {
			final Context ctx = Extension.mainContext;
			if (ctx == null) {
				return;
			}

			audioManager = (AudioManager) ctx.getSystemService(Context.AUDIO_SERVICE);
			inputManager = (InputManager) ctx.getSystemService(Context.INPUT_SERVICE);

			if (audioManager != null) {
				try {
					if (audioManager.getMode() != AudioManager.MODE_NORMAL) {
						audioManager.setMode(AudioManager.MODE_NORMAL);
					}
				} catch (Throwable ignored) {
				}

				if (Build.VERSION.SDK_INT >= 17) {
					try {
						String sr = audioManager.getProperty(AudioManager.PROPERTY_OUTPUT_SAMPLE_RATE);
						if (sr != null && sr.length() > 0) {
							int parsedSr = Integer.parseInt(sr.trim());
							if (parsedSr >= 8000 && parsedSr <= 192000) {
								nativeSampleRate = parsedSr;
							}
						}
						String fpb = audioManager.getProperty(AudioManager.PROPERTY_OUTPUT_FRAMES_PER_BUFFER);
						if (fpb != null && fpb.length() > 0) {
							int parsedFpb = Integer.parseInt(fpb.trim());
							if (parsedFpb >= 16 && parsedFpb <= 8192) {
								nativeBufferSize = parsedFpb;
							}
						}
					} catch (Throwable ignored) {
					}
				}
			}

			final Activity act = Extension.mainActivity;
			if (act != null) {
				act.runOnUiThread(new Runnable() {
					@Override
					public void run() {
						try {
							act.setVolumeControlStream(AudioManager.STREAM_MUSIC);
						} catch (Throwable ignored) {
						}
					}
				});
			}

			Handler mainHandler = new Handler(Looper.getMainLooper());

			// Scan initial headphones & controllers (emits connect toast if headphones/controller are already active)
			refreshBluetoothState();
			scanInitialControllers();

			if (audioManager != null && Build.VERSION.SDK_INT >= 23) {
				audioManager.registerAudioDeviceCallback(new AudioDeviceCallback() {
					@Override
					public void onAudioDevicesAdded(AudioDeviceInfo[] addedDevices) {
						refreshBluetoothState();
					}

					@Override
					public void onAudioDevicesRemoved(AudioDeviceInfo[] removedDevices) {
						refreshBluetoothState();
					}
				}, mainHandler);
			}

			if (inputManager != null) {
				inputManager.registerInputDeviceListener(new InputManager.InputDeviceListener() {
					@Override
					public void onInputDeviceAdded(int deviceId) {
						handleControllerAdded(deviceId);
					}

					@Override
					public void onInputDeviceRemoved(int deviceId) {
						handleControllerRemoved(deviceId);
					}

					@Override
					public void onInputDeviceChanged(int deviceId) {
						handleControllerAdded(deviceId);
					}
				}, mainHandler);
			}

			initialized = true;
		} catch (Throwable ignored) {
		}
	}

	private static void queueEvent(boolean connected, String kind, String name) {
		if (name == null || name.trim().length() == 0) {
			name = "HEADPHONES".equals(kind) ? "Headphones" : "Controller";
		}
		String cleanName = name.replace("|", " ").replace("\n", " ").replace("\r", " ").trim();
		String payload = (connected ? "1|" : "0|") + kind + "|" + cleanName;
		synchronized (eventLock) {
			pendingEvents.add(payload);
		}
	}

	public static String pollDeviceEvents() {
		if (!initialized) {
			init();
		}
		synchronized (eventLock) {
			if (pendingEvents.isEmpty()) {
				return "";
			}
			StringBuilder sb = new StringBuilder();
			for (int i = 0; i < pendingEvents.size(); i++) {
				if (i > 0) sb.append("\n");
				sb.append(pendingEvents.get(i));
			}
			pendingEvents.clear();
			return sb.toString();
		}
	}

	private static boolean isBluetoothOutputType(int type) {
		return type == TYPE_BLUETOOTH_A2DP
			|| type == TYPE_BLUETOOTH_SCO
			|| type == TYPE_HEARING_AID
			|| type == TYPE_BLE_HEADSET
			|| type == TYPE_BLE_SPEAKER
			|| type == TYPE_BLE_BROADCAST;
	}

	private static boolean isExternalHeadphoneType(int type) {
		return isBluetoothOutputType(type)
			|| type == TYPE_WIRED_HEADSET
			|| type == TYPE_WIRED_HEADPHONES
			|| type == TYPE_USB_DEVICE
			|| type == TYPE_USB_ACCESSORY
			|| type == TYPE_USB_HEADSET;
	}

	private static String resolveHeadphoneName(AudioDeviceInfo dev, int type) {
		String raw = "";
		if (Build.VERSION.SDK_INT >= 23 && dev != null) {
			CharSequence prod = dev.getProductName();
			if (prod != null) {
				raw = prod.toString().trim();
			}
		}
		// Android often sets Build.MODEL as the productName for 3.5mm jack outputs
		if (raw.length() == 0 || raw.equalsIgnoreCase(Build.MODEL) || raw.equalsIgnoreCase(Build.DEVICE)) {
			if (type == TYPE_WIRED_HEADSET || type == TYPE_WIRED_HEADPHONES) {
				return "Wired Headphones";
			}
			if (type == TYPE_USB_DEVICE || type == TYPE_USB_ACCESSORY || type == TYPE_USB_HEADSET) {
				return "USB Headphones";
			}
			if (isBluetoothOutputType(type)) {
				return "Bluetooth Headphones";
			}
			return "Headphones";
		}
		return raw;
	}

	public static void refreshBluetoothState() {
		if (audioManager == null) {
			bluetoothConnected = false;
			isBleAudio = false;
			activeDeviceName = "";
			return;
		}

		boolean foundBt = false;
		boolean foundBle = false;
		String foundBtName = "";
		Set<String> currentHeadphones = new HashSet<String>();

		try {
			if (Build.VERSION.SDK_INT >= 23) {
				AudioDeviceInfo[] devices = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS);
				if (devices != null) {
					for (int i = 0; i < devices.length; i++) {
						AudioDeviceInfo dev = devices[i];
						if (dev == null) continue;
						int type = dev.getType();
						if (isExternalHeadphoneType(type)) {
							String readableName = resolveHeadphoneName(dev, type);
							currentHeadphones.add(readableName);

							if (isBluetoothOutputType(type)) {
								foundBt = true;
								if (type == TYPE_BLE_HEADSET || type == TYPE_BLE_SPEAKER || type == TYPE_BLE_BROADCAST) {
									foundBle = true;
								}
								if (foundBtName.length() == 0 || type == TYPE_BLUETOOTH_A2DP || type == TYPE_BLE_HEADSET) {
									foundBtName = readableName;
								}
							}
						}
					}
				}
			} else {
				@SuppressWarnings("deprecation")
				boolean a2dp = audioManager.isBluetoothA2dpOn() || audioManager.isBluetoothScoOn();
				foundBt = a2dp;
				if (a2dp) {
					currentHeadphones.add("Bluetooth Headphones");
					foundBtName = "Bluetooth Headphones";
				}
			}
		} catch (Throwable ignored) {
		}

		bluetoothConnected = foundBt;
		isBleAudio = foundBle;
		activeDeviceName = foundBt ? (foundBtName.length() > 0 ? foundBtName : "Bluetooth") : "";

		synchronized (eventLock) {
			// Detect newly connected headphones
			for (String hpName : currentHeadphones) {
				if (!activeHeadphoneNames.contains(hpName)) {
					queueEvent(true, "HEADPHONES", hpName);
				}
			}
			// Detect disconnected headphones
			for (String oldName : activeHeadphoneNames) {
				if (!currentHeadphones.contains(oldName)) {
					queueEvent(false, "HEADPHONES", oldName);
				}
			}
			activeHeadphoneNames.clear();
			activeHeadphoneNames.addAll(currentHeadphones);
		}
	}

	private static boolean isPhysicalGameController(InputDevice dev) {
		if (dev == null || dev.isVirtual()) {
			return false;
		}
		int sources = dev.getSources();
		boolean hasGamepad = (sources & InputDevice.SOURCE_GAMEPAD) == InputDevice.SOURCE_GAMEPAD;
		if (!hasGamepad) {
			return false;
		}
		String devName = dev.getName();
		if (devName != null) {
			String lower = devName.toLowerCase();
			if (lower.startsWith("uinput-") || lower.contains("fingerprint") || lower.contains("gpio") || lower.contains("touchpanel")) {
				return false;
			}
		}
		if (Build.VERSION.SDK_INT >= 19) {
			boolean[] keys = dev.hasKeys(
				KeyEvent.KEYCODE_BUTTON_A,
				KeyEvent.KEYCODE_BUTTON_B,
				KeyEvent.KEYCODE_BUTTON_X,
				KeyEvent.KEYCODE_BUTTON_Y
			);
			if (keys != null && keys.length >= 2 && !keys[0] && !keys[1]) {
				return false;
			}
		}
		return true;
	}

	private static void scanInitialControllers() {
		try {
			int[] ids = InputDevice.getDeviceIds();
			if (ids == null) return;
			for (int i = 0; i < ids.length; i++) {
				handleControllerAdded(ids[i]);
			}
		} catch (Throwable ignored) {
		}
	}

	private static void handleControllerAdded(int deviceId) {
		try {
			InputDevice dev = InputDevice.getDevice(deviceId);
			if (!isPhysicalGameController(dev)) {
				return;
			}
			String name = dev.getName();
			if (name == null || name.trim().length() == 0) {
				name = "Wireless Controller";
			} else {
				name = name.trim();
			}

			synchronized (eventLock) {
				if (activeControllers.containsKey(deviceId)) {
					return;
				}
				// Avoid duplicate notification if another sub-device with same controller name is already active
				boolean nameAlreadyActive = activeControllers.containsValue(name);
				activeControllers.put(deviceId, name);
				if (!nameAlreadyActive) {
					queueEvent(true, "CONTROLLER", name);
				}
			}
		} catch (Throwable ignored) {
		}
	}

	private static void handleControllerRemoved(int deviceId) {
		synchronized (eventLock) {
			String removedName = activeControllers.remove(deviceId);
			if (removedName != null && !activeControllers.containsValue(removedName)) {
				queueEvent(false, "CONTROLLER", removedName);
			}
		}
	}

	public static boolean isBluetoothConnected() {
		if (!initialized) {
			init();
		}
		return bluetoothConnected;
	}

	public static String getActiveBluetoothDeviceName() {
		if (!initialized) {
			init();
		}
		return activeDeviceName != null ? activeDeviceName : "";
	}

	public static int getEstimatedLatencyMs() {
		if (!isBluetoothConnected()) {
			return 0;
		}

		int fallbackMs = isBleAudio ? 110 : 165;
		if (audioManager == null) {
			return fallbackMs;
		}

		try {
			if (!latencyMethodChecked) {
				latencyMethodChecked = true;
				try {
					getOutputLatencyMethod = AudioManager.class.getMethod("getOutputLatency", int.class);
				} catch (Throwable ignored) {
					getOutputLatencyMethod = null;
				}
			}

			if (getOutputLatencyMethod != null) {
				Object result = getOutputLatencyMethod.invoke(audioManager, AudioManager.STREAM_MUSIC);
				if (result instanceof Integer) {
					int reportedMs = ((Integer) result).intValue();
					if (reportedMs >= 45 && reportedMs <= 600) {
						return reportedMs;
					}
				}
			}
		} catch (Throwable ignored) {
		}

		return fallbackMs;
	}

	public static int getNativeSampleRate() {
		if (!initialized) {
			init();
		}
		return nativeSampleRate;
	}

	public static int getNativeBufferSize() {
		if (!initialized) {
			init();
		}
		return nativeBufferSize;
	}
}
