package mobile.options;

import options.BaseOptionsMenu;
import options.Option;

class BluetoothDelaySubState extends BaseOptionsMenu
{
	var statusTxt:FlxText;
	var _lastStatusText:String = '';

	public function new()
	{
		title = 'Bluetooth Delay';
		rpcTitle = 'Bluetooth Delay Menu';

		BluetoothAudioUtil.refreshState();

		var option:Option = new Option('Bluetooth Auto-Offset',
			'Automatically applies Bluetooth audio delay compensation when wireless headphones are connected,\nwithout altering your normal Speaker Note Offset.',
			'bluetoothAutoOffset',
			BOOL);
		option.onChange = () -> {
			BluetoothAudioUtil.refreshState();
			updateStatusText();
		};
		addOption(option);

		option = new Option('Auto-Detect BT Latency',
			'Automatically reads Bluetooth output latency from Android + adds Bluetooth Offset Adjust.\nUncheck to set a manual Bluetooth offset only.',
			'bluetoothAutoDetect',
			BOOL);
		option.onChange = () -> {
			BluetoothAudioUtil.refreshState();
			updateStatusText();
		};
		addOption(option);

		option = new Option('Bluetooth Offset Adjust',
			'Fine-tune Bluetooth audio offset in milliseconds (or full manual Bluetooth offset when Auto-Detect is off).',
			'bluetoothOffset',
			INT);
		option.displayFormat = '%vms';
		option.scrollSpeed = 40;
		option.minValue = -500;
		option.maxValue = 500;
		option.onChange = () -> updateStatusText();
		addOption(option);

		option = new Option('Mute Hitsound on Bluetooth',
			'Automatically mutes note hitsound ticks while Bluetooth headphones are connected\nso delayed clicks do not throw off your rhythm.',
			'bluetoothMuteHitsound',
			BOOL);
		addOption(option);

		option = new Option('Calibrate Beat Delay',
			'Open the visual/audio Beat Delay calibration screen to test and fine-tune your offset live.',
			'',
			BUTTON);
		option.onChange = () -> {
			removeTouchPad();
			persistentUpdate = false;
			ClientPrefs.saveSettings();
			MusicBeatState.switchState(new options.NoteOffsetState(true));
		};
		addOption(option);

		super();

		statusTxt = new FlxText(20, 18, FlxG.width - 40, '', 20);
		statusTxt.setFormat(Paths.font("vcr.ttf"), 20, FlxColor.WHITE, RIGHT, FlxTextBorderStyle.OUTLINE, FlxColor.BLACK);
		statusTxt.scrollFactor.set();
		statusTxt.borderSize = 1.8;
		add(statusTxt);
		updateStatusText();
	}

	function updateStatusText():Void
	{
		if (statusTxt == null)
			return;

		var btConnected:Bool = BluetoothAudioUtil.isBluetoothConnected();
		var effOffset:Int = ClientPrefs.getEffectiveNoteOffset();
		var newStr:String;

		if (btConnected)
		{
			var devName:String = BluetoothAudioUtil.getDeviceName();
			var btLabel:String = (devName != null && devName.length > 0) ? devName : 'Bluetooth';
			if (!ClientPrefs.data.bluetoothAutoOffset)
			{
				newStr = 'Audio: $btLabel (Auto-Offset OFF) | Effective Offset: ${effOffset}ms';
				statusTxt.color = 0xFFFFCC66;
			}
			else if (ClientPrefs.data.bluetoothAutoDetect)
			{
				var autoMs:Int = BluetoothAudioUtil.getDetectedLatencyMs();
				var sign:String = ClientPrefs.data.bluetoothOffset >= 0 ? '+' : '';
				newStr = 'Audio: $btLabel | Effective: ${effOffset}ms (Auto ${autoMs}ms $sign${ClientPrefs.data.bluetoothOffset}ms)';
				statusTxt.color = 0xFF66FFCC;
			}
			else
			{
				newStr = 'Audio: $btLabel | Effective: ${effOffset}ms (Manual ${ClientPrefs.data.bluetoothOffset}ms)';
				statusTxt.color = 0xFF66FFCC;
			}
		}
		else
		{
			newStr = 'Audio: Speaker / Wired | Effective Offset: ${effOffset}ms';
			statusTxt.color = FlxColor.WHITE;
		}

		if (newStr != _lastStatusText)
		{
			_lastStatusText = newStr;
			statusTxt.text = newStr;
		}
	}

	override function update(elapsed:Float)
	{
		BluetoothAudioUtil.poll(elapsed, 0.5);
		updateStatusText();
		super.update(elapsed);
	}
}
