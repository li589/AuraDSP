#include <string.h>
#include <stdlib.h>
#include <math.h>
#include "../jdsp_header.h"
void StereoEnhancementRefresh(JamesDSPLib *jdsp)
{
	WarpedPFB *subband0 = (WarpedPFB *)jdsp->sterEnh.subband[0];
	WarpedPFB *subband1 = (WarpedPFB *)jdsp->sterEnh.subband[1];
	/* [PATCHED-AuraDSP P-080 2026-12-10] 初始化 OOM 时关闭舞台并跳过
	 * 后续对未建表 Sk/频带指针的读取；Enable 需重新检查 ready。 */
	jdsp->sterEnh.ready = (initWarpedPFB(subband0, jdsp->fs, 5, 2) == 0) ? 1 : 0;
	if (!jdsp->sterEnh.ready)
	{
		jdsp->sterEnhEnabled = 0;
		return;
	}
	assignPtrWarpedPFB(subband1, 5, 2);
	float ms = 1.2f; // 1.2 ms
	for (unsigned int i = 0; i < 5; i++)
		jdsp->sterEnh.emaAlpha[i] = 1.0f - powf(10.0f, (log10f(0.5f) / (ms / 1000.0f) / (jdsp->fs / (float)subband0->Sk[i])));
	/* [PATCHED-AuraDSP P-002] 刷新时回到统一 mix（分带状态由宿主重设） */
	jdsp->sterEnh.bandMixUsed = 0;
}
void StereoEnhancementSetParam(JamesDSPLib *jdsp, float mix)
{
	if (mix < 0.0f) mix = 0.0f;
	if (mix > 1.0f) mix = 1.0f;
	jdsp->sterEnh.mix = mix;
	jdsp->sterEnh.minusMix = 1.0f - mix;
	/* [PATCHED-AuraDSP P-015] 旧增益补偿已由 P-128 真展宽取代（保留编号登记）。 */
	/* [PATCHED-AuraDSP P-128 2026-12-27] 真展宽：mix 只放大侧向分量，
	 * 中置保持不动；不再做 center/side 交叉淡化，也不再用增益补偿掩盖
	 * 电平跌落（旧算法在 mix=1 会把纯中置信号完全消掉）。 */
	jdsp->sterEnh.gain = 1.0f;
}

/* [PATCHED-AuraDSP P-002 2026-10-09] 分带展宽：每子带独立 mix。
 * bandMixUsed=0 时 Process 走上游统一 mix 路径，行为逐字节一致。 */
void StereoEnhancementSetBandMix(JamesDSPLib *jdsp, int band, float mix)
{
	if (band < 0 || band > 4)
		return;
	if (mix < 0.0f)
		mix = 0.0f;
	if (mix > 1.0f)
		mix = 1.0f;
	jdsp->sterEnh.bandMix[band] = mix;
	jdsp->sterEnh.bandMixUsed = 1;
}

void StereoEnhancementUseUnifiedMix(JamesDSPLib *jdsp)
{
	jdsp->sterEnh.bandMixUsed = 0;
}
void StereoEnhancementConstructor(JamesDSPLib *jdsp)
{
	StereoEnhancementRefresh(jdsp);
}
void StereoEnhancementDestructor(JamesDSPLib *jdsp)
{
}
void StereoEnhancementEnable(JamesDSPLib *jdsp)
{
	/* [PATCHED-AuraDSP P-080] 子带滤波器组未建成时拒绝启用 */
	jdsp->sterEnhEnabled = jdsp->sterEnh.ready ? 1 : 0;
}
void StereoEnhancementDisable(JamesDSPLib *jdsp)
{
	jdsp->sterEnhEnabled = 0;
}
void StereoEnhancementProcess(JamesDSPLib *jdsp, size_t n)
{
	stereoEnhancement *snh = &jdsp->sterEnh;
	WarpedPFB *subband0 = (WarpedPFB *)snh->subband[0];
	WarpedPFB *subband1 = (WarpedPFB *)snh->subband[1];
	unsigned int *samplingPeriod = subband0->decimationCounter;
	unsigned int *Sk = subband0->Sk;
	float *bandLeft = subband0->subbandData;
	float *bandRight = subband1->subbandData;
	float y1, y2;
	for (size_t i = 0; i < n; i++)
	{
		analysisWarpedPFBStereo(subband0, subband1, &jdsp->tmpBuffer[0][i], &jdsp->tmpBuffer[1][i]);
		for (int j = 0; j < 5; j++)
		{
			if (samplingPeriod[j] == Sk[j])
			{
				float sum = bandLeft[j] + bandRight[j];
				float diff = bandLeft[j] - bandRight[j];
				float sumSq = sum * sum;
				float diffSq = diff * diff;
				snh->sumStates[j] = snh->sumStates[j] * (1.0f - snh->emaAlpha[j]) + sumSq * snh->emaAlpha[j];
				snh->diffStates[j] = snh->diffStates[j] * (1.0f - snh->emaAlpha[j]) + diffSq * snh->emaAlpha[j];
				float centre = 0.0f;
				if (sumSq > FLT_EPSILON)
					centre = (0.5f - sqrtf(snh->diffStates[j] / snh->sumStates[j]) * 0.5f) * sum;
				/* [PATCHED-AuraDSP P-002/P-128] 分带真展宽：mix 只放大侧向分量，
				 * 中置保持；bandMixUsed=1 时按带取值。 */
				float aura_m = snh->mix;
				if (snh->bandMixUsed)
					aura_m = snh->bandMix[j];
				const float aura_side_gain = 1.0f + aura_m;
				bandLeft[j] = centre + (bandLeft[j] - centre) * aura_side_gain;
				bandRight[j] = centre + (bandRight[j] - centre) * aura_side_gain;
			}
		}
		synthesisWarpedPFBStereo(subband0, subband1, &y1, &y2);
		jdsp->tmpBuffer[0][i] = y1 * snh->gain;
		jdsp->tmpBuffer[1][i] = y2 * snh->gain;
	}
}