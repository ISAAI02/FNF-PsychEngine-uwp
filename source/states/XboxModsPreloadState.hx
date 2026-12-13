package states;

#if winrt
import flixel.ui.FlxBar;
import flixel.ui.FlxBar.FlxBarFillDirection;
import openfl.utils.Assets as OpenFlAssets;

class XboxModsPreloadState extends MusicBeatState
{
	private var returnToModsMenu:Bool = false;
	private var uiShown:Bool = false;
	private var silentGrace:Float = 0.20;
	private var finished:Bool = false;
	private var maxTargetPct:Float = 0;

	private var bg:FlxSprite;
	private var funkay:FlxSprite;
	private var panelBg:FlxSprite;
	private var titleTxt:FlxText;
	private var statusTxt:FlxText;
	private var progressBar:FlxBar;
	private var percentTxt:FlxText;
	private var displayPercent:Float = 0;

	public function new(returnToModsMenu:Bool = false)
	{
		super();
		this.returnToModsMenu = returnToModsMenu;
	}

	override function create()
	{
		FlxTransitionableState.skipNextTransIn = true;
		super.create();

		Paths.resetModRamCache();
		StorageUtil.startInitialUSBModsLoad();

		if (returnToModsMenu)
			showLoadingUI();
	}

	private function showLoadingUI():Void
	{
		if (uiShown)
			return;
		uiShown = true;

		bg = new FlxSprite(0, 0).makeGraphic(FlxG.width, FlxG.height, 0xFF160B26);
		add(bg);

		if (OpenFlAssets.exists('assets/shared/images/menuDesat.png', IMAGE))
		{
			funkay = new FlxSprite().loadGraphic(OpenFlAssets.getBitmapData('assets/shared/images/menuDesat.png'));
			funkay.color = 0xFF3E2B6E;
			funkay.alpha = 0.45;
			funkay.setGraphicSize(FlxG.width, FlxG.height);
			funkay.updateHitbox();
			funkay.screenCenter();
			add(funkay);
		}

		panelBg = new FlxSprite(140, 210).makeGraphic(FlxG.width - 280, 300, 0xCC000000);
		add(panelBg);

		final vcrFont:String = 'assets/fonts/vcr.ttf';

		titleTxt = new FlxText(160, 240, FlxG.width - 320, 'PREPARANDO LISTA DE MODS Y CANCIONES (USB)', 26);
		titleTxt.setFormat(vcrFont, 26, FlxColor.WHITE, CENTER, FlxTextBorderStyle.OUTLINE, FlxColor.BLACK);
		titleTxt.borderSize = 2;
		add(titleTxt);

		statusTxt = new FlxText(160, 305, FlxG.width - 320, 'Buscando carpeta xbox/mods en memoria USB...', 20);
		statusTxt.setFormat(vcrFont, 20, 0xFFD6CCFF, CENTER, FlxTextBorderStyle.OUTLINE, FlxColor.BLACK);
		statusTxt.borderSize = 1.5;
		add(statusTxt);

		progressBar = new FlxBar(200, 395, FlxBarFillDirection.LEFT_TO_RIGHT, FlxG.width - 400, 30, this, 'displayPercent', 0, 100, true);
		progressBar.createFilledBar(0xFF2B2240, 0xFF7B5CFF, true, FlxColor.WHITE);
		add(progressBar);

		percentTxt = new FlxText(200, 440, FlxG.width - 400, '0%', 22);
		percentTxt.setFormat(vcrFont, 22, FlxColor.WHITE, CENTER, FlxTextBorderStyle.OUTLINE, FlxColor.BLACK);
		percentTxt.borderSize = 1.5;
		add(percentTxt);
	}

	override function update(elapsed:Float)
	{
		super.update(elapsed);

		if (finished)
			return;

		// Stream discovered paths into RAM cache simultaneously while USB scan & copy run!
		Paths.drainPendingModRamEntries();

		final state:Int = StorageUtil.getUSBLoadState();
		final foundMods:Bool = StorageUtil.didFindUSBMods();

		if (!uiShown && state != 2)
		{
			silentGrace -= elapsed;
			if (silentGrace <= 0)
				showLoadingUI();
		}

		if (uiShown)
		{
			final stillScanning:Bool = StorageUtil.isUSBScanStillRunning();
			final total:Int = StorageUtil.getUSBTotalFiles();
			final done:Int = StorageUtil.getUSBDoneFiles();
			final curMod:String = StorageUtil.getUSBCurrentMod();
			final modLabel:String = (curMod != null && curMod.length > 0) ? curMod : 'xbox/mods';
			final directMode:Bool = StorageUtil.isDirectUsbMode();
			final actionPrefix:String = directMode ? 'Indexando mods directo desde USB' : 'Escaneando y guardando en cache';

			if (!foundMods && state != 2)
			{
				statusTxt.text = 'Revisando memoria USB (xbox/mods)...';
				displayPercent = 5;
				percentTxt.text = '...';
			}
			else if (total <= 0 && stillScanning)
			{
				maxTargetPct = Math.max(maxTargetPct, 10);
				displayPercent = FlxMath.lerp(displayPercent, maxTargetPct, FlxMath.bound(elapsed * 14, 0, 1));
				statusTxt.text = '$actionPrefix: $modLabel...';
				percentTxt.text = '${Math.floor(maxTargetPct)}%';
			}
			else
			{
				final cap:Float = stillScanning ? 88.0 : 100.0;
				final rawPct:Float = (total > 0) ? ((done / total) * cap) : cap;
				maxTargetPct = Math.max(maxTargetPct, Math.max(0, Math.min(cap, rawPct)));
				displayPercent = FlxMath.lerp(displayPercent, maxTargetPct, FlxMath.bound(elapsed * 14, 0, 1));
				if (!stillScanning && done >= total)
					displayPercent = 100;

				final shownPct:Int = Math.floor(maxTargetPct);
				statusTxt.text = '$actionPrefix: $modLabel ($done / $total)';
				percentTxt.text = '$shownPct%';
			}
		}

		if (state == 2)
		{
			finished = true;
			displayPercent = 100;
			if (uiShown)
			{
				statusTxt.text = foundMods ? 'Listo.' : 'No se detectaron mods en USB.';
				percentTxt.text = '100%';
			}

			StorageUtil.finalizeUSBModsSession();
			StorageUtil.markUSBModsFinalized();
			Paths.finalizeModRamCache();
			Mods.reloadModListOnce();
			Mods.pushGlobalMods();
			Mods.loadTopMod();

			FlxTransitionableState.skipNextTransIn = !uiShown;
			FlxTransitionableState.skipNextTransOut = !uiShown;

			if (returnToModsMenu)
				MusicBeatState.switchState(new ModsMenuState());
			else
				MusicBeatState.switchState(new TitleState());
		}
	}
}
#end
