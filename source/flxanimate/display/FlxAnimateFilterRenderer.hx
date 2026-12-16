package flxanimate.display;

import openfl.utils.ByteArray;
import flxanimate.filters.MaskShader;
import openfl.filters.ShaderFilter;
import flixel.FlxCamera;
import openfl.display.BlendMode;
import openfl.display3D.Context3DClearMask;
import openfl.display3D.Context3D;
import flixel.math.FlxPoint;
import lime.graphics.cairo.Cairo;
import openfl.display.DisplayObjectRenderer;
import openfl.filters.BlurFilter;
import openfl.display.Graphics;
import flixel.FlxG;
import openfl.display.OpenGLRenderer;
import openfl.geom.Rectangle;
import openfl.display.BitmapData;
import openfl.filters.BitmapFilter;
import openfl.geom.Matrix;
import openfl.geom.ColorTransform;
import openfl.geom.Point;

import openfl.display._internal.Context3DGraphics;
#if (js && html5)
import openfl.display.CanvasRenderer;
import openfl.display._internal.CanvasGraphics as GfxRenderer;
import lime._internal.graphics.ImageCanvasUtil;
#else
import openfl.display.CairoRenderer;
import openfl.display._internal.CairoGraphics as GfxRenderer;
#end

@:access(openfl.display.OpenGLRenderer)
@:access(openfl.filters.BitmapFilter)
@:access(openfl.geom.Rectangle)
@:access(openfl.display.Stage)
@:access(openfl.display.Graphics)
@:access(openfl.display.Shader)
@:access(openfl.display.BitmapData)
@:access(openfl.geom.ColorTransform)
@:access(openfl.display.DisplayObject)
@:access(openfl.display3D.Context3D)
@:access(openfl.display.CanvasRenderer)
@:access(openfl.display.CairoRenderer)
class FlxAnimateFilterRenderer
{
	var renderer:OpenGLRenderer;
	var context:Context3D;
	@:privateAccess
	var maskShader:flxanimate.filters.MaskShader;

	var maskFilter:ShaderFilter;

	public function new()
	{
	}

	private function ensureRenderer():Bool
	{
		if (renderer != null)
		{
			if (maskShader == null)
				maskShader = new MaskShader();
			if (maskFilter == null)
				maskFilter = new ShaderFilter(maskShader);
			return true;
		}
		if (FlxG.game == null || FlxG.game.stage == null || FlxG.game.stage.context3D == null)
			return false;

		try
		{
			renderer = new OpenGLRenderer(FlxG.game.stage.context3D);
			renderer.__worldTransform = new Matrix();
			renderer.__worldColorTransform = new ColorTransform();
			maskShader = new MaskShader();
			maskFilter = new ShaderFilter(maskShader);
			return true;
		}
		catch (e:Dynamic)
		{
			return false;
		}
	}

	@:noCompletion function setRenderer(renderer:DisplayObjectRenderer, rect:Rectangle)
	{
		@:privateAccess
		if (renderer != null && rect != null && FlxG.game != null && FlxG.game.stage != null && FlxG.game.stage.__renderer != null)
		{
			var displayObject = FlxG.game;
			var pixelRatio = FlxG.game.stage.__renderer.__pixelRatio;

			var offsetX = rect.x > 0 ? Math.ceil(rect.x) : Math.floor(rect.x);
			var offsetY = rect.y > 0 ? Math.ceil(rect.y) : Math.floor(rect.y);
			if (renderer.__worldTransform == null)
			{
				renderer.__worldTransform = new Matrix();
				renderer.__worldColorTransform = new ColorTransform();
			}
			if (displayObject.__cacheBitmapColorTransform == null) displayObject.__cacheBitmapColorTransform = new ColorTransform();

			renderer.__stage = displayObject.stage;

			renderer.__allowSmoothing = true;
			renderer.__setBlendMode(NORMAL);
			renderer.__worldAlpha = 1 / displayObject.__worldAlpha;

			renderer.__worldTransform.identity();
			renderer.__worldTransform.invert();
			renderer.__worldTransform.tx -= offsetX;
			renderer.__worldTransform.ty -= offsetY;

			renderer.__pixelRatio = pixelRatio;
		}
	}

	public function applyFilter(bmp:BitmapData, target:BitmapData, target1:BitmapData, target2:BitmapData, filters:Array<BitmapFilter>, rect:Rectangle, ?mask:BitmapData, ?maskPos:FlxPoint)
	{
		if (!ensureRenderer() || bmp == null || target == null || rect == null)
			return;
		if (renderer.__context3D == null || renderer.__context3D.__state == null)
			return;

		var cacheRTT = renderer.__context3D.__state.renderToTexture;
		var cacheRTTDepthStencil = renderer.__context3D.__state.renderToTextureDepthStencil;
		var cacheRTTAntiAlias = renderer.__context3D.__state.renderToTextureAntiAlias;
		var cacheRTTSurfaceSelector = renderer.__context3D.__state.renderToTextureSurfaceSelector;

		var pushedMask:Bool = false;
		try
		{
			if (mask != null && maskPos != null)
			{
				maskShader.relativePos.value[0] = maskPos.x;
				maskShader.relativePos.value[1] = maskPos.y;
				maskShader.mainPalette.input = mask;
				maskFilter.invalidate();
				if (filters == null)
					filters = [maskFilter];
				else
					filters.push(maskFilter);
				pushedMask = true;
			}
			renderer.__setBlendMode(NORMAL);
			renderer.__worldAlpha = 1;

			renderer.__worldTransform.identity();
			renderer.__worldColorTransform.__identity();

			var bitmap:BitmapData = target;
			var bitmap2 = target1;
			var bitmap3 = target2;

			if (bmp.__renderTransform != null)
				bmp.__renderTransform.translate(Math.abs(rect.x), Math.abs(rect.y));
			renderer.__setRenderTarget(bitmap);
			renderer.__renderFilterPass(bmp, renderer.__defaultDisplayShader, true);
			if (bmp.__renderTransform != null)
				bmp.__renderTransform.identity();

			if (filters != null)
			{
				for (filter in filters)
				{
					if (filter == null) continue;
					if (filter.__preserveObject && bitmap3 != null)
					{
						renderer.__setRenderTarget(bitmap3);
						renderer.__renderFilterPass(bitmap, renderer.__defaultDisplayShader, filter.__smooth);
					}

					if (bitmap2 != null)
					{
						for (i in 0...filter.__numShaderPasses)
						{
							renderer.__setBlendMode(filter.__shaderBlendMode);
							renderer.__setRenderTarget(bitmap2);
							renderer.__renderFilterPass(bitmap, filter.__initShader(renderer, i, (filter.__preserveObject) ? bitmap3 : null), filter.__smooth);

							renderer.__setRenderTarget(bitmap);
							renderer.__renderFilterPass(bitmap2, renderer.__defaultDisplayShader, filter.__smooth);
						}
					}

					filter.__renderDirty = false;
				}

				if (pushedMask && mask != null)
				{
					filters.pop();
					pushedMask = false;
				}

				var gl = renderer.__gl;
				var renderBuffer = bitmap.getTexture(renderer.__context3D);
				if (gl != null && renderBuffer != null && bitmap.image != null && bitmap.image.data != null && bitmap.width > 0 && bitmap.height > 0)
				{
					@:privateAccess
					gl.readPixels(0, 0, bitmap.width, bitmap.height, #if winrt gl.RGBA #else renderBuffer.__format #end, gl.UNSIGNED_BYTE, bitmap.image.data);
					bitmap.image.version = 0;
					@:privateAccess
					bitmap.__textureVersion = -1;
				}
			}
		}
		catch (e:Dynamic)
		{
			if (pushedMask && filters != null)
				filters.pop();
		}

		if (cacheRTT != null)
			renderer.__context3D.setRenderToTexture(cacheRTT, cacheRTTDepthStencil, cacheRTTAntiAlias, cacheRTTSurfaceSelector);
		else
			renderer.__context3D.setRenderToBackBuffer();
	}

	public function applyBlend(blend:BlendMode, bitmap:BitmapData)
	{
		if (bitmap == null || bitmap.width <= 0 || bitmap.height <= 0)
			return bitmap;

		bitmap.__update(false, true);
		var bmp = new BitmapData(bitmap.width, bitmap.height, 0);

		#if (js && html5)
		ImageCanvasUtil.convertToCanvas(bmp.image);
		@:privateAccess
		var renderer = new CanvasRenderer(bmp.image.buffer.__srcContext);
		#else
		var renderer = new CairoRenderer(new Cairo(bmp.getSurface()));
		#end

		var m = new Matrix();
		var c = new ColorTransform();
		renderer.__allowSmoothing = true;
		renderer.__overrideBlendMode = blend;
		renderer.__worldTransform = m;
		renderer.__worldAlpha = 1;
		renderer.__worldColorTransform = c;

		renderer.__setBlendMode(blend);
		#if (js && html5)
		bmp.__drawCanvas(bitmap, renderer);
		#else
		bmp.__drawCairo(bitmap, renderer);
		#end

		return bitmap;
	}

	public function graphicstoBitmapData(gfx:Graphics, ?target:BitmapData = null)
	{
		if (!ensureRenderer() || gfx == null || gfx.__bounds == null || gfx.__owner == null)
			return null;

		var context = renderer.__context3D;
		if (context == null || context.__state == null)
			return null;

		var bounds = gfx.__owner.getBounds(null);
		if (bounds == null)
			return null;

		var w:Int = Math.ceil(bounds.width);
		var h:Int = Math.ceil(bounds.height);
		if (w <= 0 || h <= 0)
			return null;

		var cacheRTT = context.__state.renderToTexture;
		var cacheRTTDepthStencil = context.__state.renderToTextureDepthStencil;
		var cacheRTTAntiAlias = context.__state.renderToTextureAntiAlias;
		var cacheRTTSurfaceSelector = context.__state.renderToTextureSurfaceSelector;

		var bmp = (target == null) ? new BitmapData(w, h, true, 0) : target;
		if (bmp == null || bmp.width <= 0 || bmp.height <= 0)
			return null;

		try
		{
			renderer.__worldTransform.translate(-bounds.x, -bounds.y);
			renderer.__setRenderTarget(bmp);
			context.setRenderToTexture(bmp.getTexture(context));

			Context3DGraphics.render(gfx, renderer);

			renderer.__worldTransform.identity();

			var gl = renderer.__gl;
			var renderBuffer = bmp.getTexture(context);
			if (gl != null && renderBuffer != null && bmp.image != null && bmp.image.data != null && bmp.width > 0 && bmp.height > 0)
			{
				@:privateAccess
				gl.readPixels(0, 0, Math.round(bmp.width), Math.round(bmp.height), #if winrt gl.RGBA #else renderBuffer.__format #end, gl.UNSIGNED_BYTE, bmp.image.data);
			}
		}
		catch (e:Dynamic)
		{
			renderer.__worldTransform.identity();
		}

		if (cacheRTT != null)
		{
			renderer.__context3D.setRenderToTexture(cacheRTT, cacheRTTDepthStencil, cacheRTTAntiAlias, cacheRTTSurfaceSelector);
		}
		else
		{
			renderer.__context3D.setRenderToBackBuffer();
		}

		return bmp;
	}
}
