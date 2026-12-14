package shaders;

import flixel.system.FlxAssets.FlxShader;
import openfl.display.BitmapData;
import openfl.display3D.Context3DTextureFilter;
import openfl.display3D.Context3DWrapMode;

class VideoSmoothMotionShader extends FlxShader
{
	@:glFragmentHeader('
		uniform bool hasTransform;
		uniform bool hasColorTransform;
		uniform sampler2D prevBitmap;
		uniform float uBlend;
		uniform vec2 uTexelStep;

		vec4 applyFlxTransform(vec4 color)
		{
			if (!hasTransform)
			{
				return color;
			}

			if (color.a == 0.0)
			{
				return vec4(0.0, 0.0, 0.0, 0.0);
			}

			if (!hasColorTransform)
			{
				return color * openfl_Alphav;
			}

			color = vec4(color.rgb / color.a, color.a);

			mat4 colorMultiplier = mat4(0.0);
			colorMultiplier[0][0] = openfl_ColorMultiplierv.x;
			colorMultiplier[1][1] = openfl_ColorMultiplierv.y;
			colorMultiplier[2][2] = openfl_ColorMultiplierv.z;
			colorMultiplier[3][3] = openfl_ColorMultiplierv.w;

			color = clamp(openfl_ColorOffsetv + (color * colorMultiplier), 0.0, 1.0);

			if (color.a > 0.0)
			{
				return vec4(color.rgb * color.a * openfl_Alphav, color.a * openfl_Alphav);
			}
			return vec4(0.0, 0.0, 0.0, 0.0);
		}
	')
	@:glFragmentSource('
		#pragma header

		float smoothLuma(vec3 c)
		{
			return dot(c, vec3(0.299, 0.587, 0.114));
		}

		void main(void)
		{
			vec2 uv = openfl_TextureCoordv;
			vec4 currRaw = texture2D(bitmap, uv);
			float blend = clamp(uBlend, 0.0, 1.0);

			if (blend >= 0.995)
			{
				gl_FragColor = applyFlxTransform(currRaw);
				return;
			}

			vec4 prevRaw = texture2D(prevBitmap, uv);
			if (currRaw.a <= 0.001 || prevRaw.a <= 0.001)
			{
				gl_FragColor = applyFlxTransform(currRaw);
				return;
			}

			float currLum = smoothLuma(currRaw.rgb);
			float prevLum = smoothLuma(prevRaw.rgb);
			float diffLum = abs(currLum - prevLum);
			vec3 rgbDiff = abs(currRaw.rgb - prevRaw.rgb);
			float maxChanDiff = max(rgbDiff.r, max(rgbDiff.g, rgbDiff.b));

			// Hard scene-cut & flash guard prevents ghosting when camera cuts abruptly
			float cutWeight = 1.0 - smoothstep(0.18, 0.38, max(diffLum, maxChanDiff * 0.72));
			if (cutWeight <= 0.01)
			{
				gl_FragColor = applyFlxTransform(currRaw);
				return;
			}

			// Local bidirectional gradient micro-flow for Xiaomi-like MEMC frame interpolation
			vec2 stepX = vec2(uTexelStep.x, 0.0);
			vec2 stepY = vec2(0.0, uTexelStep.y);
			float gx = smoothLuma(texture2D(bitmap, clamp(uv + stepX, vec2(0.0), vec2(1.0))).rgb)
				- smoothLuma(texture2D(bitmap, clamp(uv - stepX, vec2(0.0), vec2(1.0))).rgb);
			float gy = smoothLuma(texture2D(bitmap, clamp(uv + stepY, vec2(0.0), vec2(1.0))).rgb)
				- smoothLuma(texture2D(bitmap, clamp(uv - stepY, vec2(0.0), vec2(1.0))).rgb);

			float dt = currLum - prevLum;
			vec2 grad = vec2(gx, gy);
			float g2 = dot(grad, grad) + 0.02;
			vec2 flow = clamp(-dt * grad / g2, vec2(-1.6), vec2(1.6)) * uTexelStep;

			float t = smoothstep(0.0, 1.0, blend);
			vec2 uvPrev = clamp(uv + flow * t, vec2(0.0), vec2(1.0));
			vec2 uvCurr = clamp(uv - flow * (1.0 - t), vec2(0.0), vec2(1.0));

			vec4 prevSample = texture2D(prevBitmap, uvPrev);
			vec4 currSample = texture2D(bitmap, uvCurr);
			vec4 interp = mix(prevSample, currSample, t);
			vec4 finalColor = mix(currRaw, interp, cutWeight);

			gl_FragColor = applyFlxTransform(finalColor);
		}
	')
	public function new()
	{
		super();
		uBlend.value = [1.0];
		uTexelStep.value = [1.0 / 1280.0, 1.0 / 720.0];
	}

	public function setFrameState(blend:Float, prev:Null<BitmapData>, width:Int, height:Int):Void
	{
		if (prev != null)
		{
			prevBitmap.input = prev;
			prevBitmap.filter = Context3DTextureFilter.LINEAR;
			prevBitmap.wrap = Context3DWrapMode.CLAMP;
		}
		if (uBlend.value == null || uBlend.value.length < 1)
			uBlend.value = [blend];
		else
			uBlend.value[0] = blend;

		final tx:Float = (width > 0) ? (1.0 / width) : (1.0 / 1280.0);
		final ty:Float = (height > 0) ? (1.0 / height) : (1.0 / 720.0);
		if (uTexelStep.value == null || uTexelStep.value.length < 2)
			uTexelStep.value = [tx, ty];
		else
		{
			uTexelStep.value[0] = tx;
			uTexelStep.value[1] = ty;
		}
	}
}
