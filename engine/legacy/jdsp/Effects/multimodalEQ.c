#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <float.h>
#include "../jdsp_header.h"

/* [PATCHED-AuraDSP P-090] T9 test-only gate: the concurrency test holds
 * the RT block after it has loaded its IIR set, then performs two rapid
 * control updates and proves the set the RT is reading was not rewritten.
 * Stays 0 in production (single predictable branch). */
volatile long auraEqTestGate = 0;
volatile long auraEqTestGateEntered = 0;
/* [PATCHED-AuraDSP P-110 2026-12-21] L-5：测试门有界自旋。旧实现是无界
 * RT 自旋且全局不随实例复位：测试异常退出 / 同进程重建引擎后门残留 1，
 * 音频线程永久停摆。现在至多自旋 kAuraTestGateMaxSpins 次（volatile 写自旋，约数十 ms 量级，
 * 远大于测试的正常等待），超时视为卡死：清门放行，音频线程自愈而非停摆；
 * 测试侧若真在等 entered，会看到它先置 1（协议不变）。生产恒 0，单分支。 */
#define kAuraTestGateMaxSpins (1 << 25)
static void aura_eq_test_gate_wait(void)
{
	if (!auraEqTestGate) {
		auraEqTestGateEntered = 0;
		return;
	}
	volatile long spins = kAuraTestGateMaxSpins;
	auraEqTestGateEntered = 1;
	while (auraEqTestGate && --spins > 0)
		auraEqTestGateEntered = 1; /* volatile 写同时充当自旋体（不依赖平台内建/头文件） */
	if (auraEqTestGate)
		auraEqTestGate = 0; /* 卡死自愈：测试已不在管这枚门 */
	auraEqTestGateEntered = 0;
}

/* [PATCHED-AuraDSP P-064] RT 在途计数与活动指针的原子发布。 */
static long eq_inflight_inc(volatile long *p)
{
#ifdef _WIN32
	return _InterlockedIncrement(p);
#else
	return __sync_add_and_fetch((long*)p, 1);
#endif
}
static long eq_inflight_dec(volatile long *p)
{
#ifdef _WIN32
	return _InterlockedDecrement(p);
#else
	return __sync_sub_and_fetch((long*)p, 1);
#endif
}
static long eq_counter_load(volatile long *p)
{
#ifdef _WIN32
	return _InterlockedCompareExchange(p, 0, 0);
#else
	return __sync_val_compare_and_swap((long*)p, 0, 0);
#endif
}
static FFTConvolver2x2 *eq_active_load(JamesDSPLib *jdsp)
{
#ifdef _WIN32
	return (FFTConvolver2x2*)_InterlockedCompareExchangePointer(
		(void**)&jdsp->mEQ.activeConv, NULL, NULL);
#else
	return __atomic_load_n(&jdsp->mEQ.activeConv, __ATOMIC_ACQUIRE);
#endif
}
static void eq_active_store(JamesDSPLib *jdsp, FFTConvolver2x2 *next)
{
#ifdef _WIN32
	_InterlockedExchangePointer((void**)&jdsp->mEQ.activeConv, next);
#else
	__atomic_store_n(&jdsp->mEQ.activeConv, next, __ATOMIC_RELEASE);
#endif
}
/* [PATCHED-AuraDSP P-072] IIR 活动集索引的原子读写（与 P-064 同惯例）。 */
static long eq_iir_active_load(JamesDSPLib *jdsp)
{
#ifdef _WIN32
	return _InterlockedCompareExchange(&jdsp->mEQ.iirActive, 0, 0);
#else
	return __atomic_load_n(&jdsp->mEQ.iirActive, __ATOMIC_SEQ_CST) /* P-106 */;
#endif
}
static void eq_iir_active_store(JamesDSPLib *jdsp, long idx)
{
#ifdef _WIN32
	_InterlockedExchange(&jdsp->mEQ.iirActive, idx);
#else
	__atomic_store_n(&jdsp->mEQ.iirActive, idx, __ATOMIC_SEQ_CST) /* P-106 */;
#endif
}

/* [PATCHED-AuraDSP P-090] 任意 long 字段的原子写（iirRtSet/iirPendingSet）。 */
static void eq_iir_long_store(volatile long *p, long v)
{
#ifdef _WIN32
	_InterlockedExchange(p, v);
#else
	__atomic_store_n(p, v, __ATOMIC_SEQ_CST) /* P-106 */;
#endif
}
static long eq_iir_rt_load(JamesDSPLib *jdsp)
{
	return eq_counter_load(&jdsp->mEQ.iirRtSet);
}
static void eq_iir_rt_store(JamesDSPLib *jdsp, long idx)
{
	eq_iir_long_store(&jdsp->mEQ.iirRtSet, idx);
}
/* [PATCHED-AuraDSP P-072] 发布已写满的影子集：守卫与 eq_refresh_fir
 * 相同——RT 在途且自上次发布以来未跑满 1 块时延后（iirPending 保持
 * 置位），由下一次 AxisInterpolation 或 Enable 重试，绝不改写 RT
 * 可能仍在读的退役集。 */
static int eq_publish_iir(JamesDSPLib *jdsp)
{
	if (!jdsp->mEQ.iirPending)
		return 1;
	const long inFlight = eq_counter_load(&jdsp->mEQ.convInFlight);
	const long procCount = eq_counter_load(&jdsp->mEQ.convProcCount);
	if (inFlight != 0 && procCount - jdsp->mEQ.iirSwapProc < 1)
		return 0;
	/* P-090：发布的是写侧显式选定的 pendingSet（不再由 1-active 推断）。 */
	eq_iir_active_store(jdsp, jdsp->mEQ.iirPendingSet);
	jdsp->mEQ.iirSwapProc = procCount;
	jdsp->mEQ.iirPending = 0;
	return 1;
}
/* [PATCHED-AuraDSP P-006] EQ 卷积器双缓冲：控制线程在非活动实例上重建 IR，
 * 块边界原子换指针；convProcCount/convSwapProc 在途守卫防换出竞争。 */
static int eq_refresh_fir(JamesDSPLib *jdsp, float *eqFil)
{
	FFTConvolver2x2 *active = eq_active_load(jdsp);
	FFTConvolver2x2 *buildTarget = (active == &jdsp->mEQ.conv)
		? &jdsp->mEQ.convB : &jdsp->mEQ.conv;
	if (!jdsp->mEQ.instance.convState._initialized || !buildTarget->_initialized)
		return 0;
	const long inFlight = eq_counter_load(&jdsp->mEQ.convInFlight);
	const long procCount = eq_counter_load(&jdsp->mEQ.convProcCount);
	if (inFlight != 0 && procCount - jdsp->mEQ.convSwapProc < 1)
		return 0;
	FFTConvolver2x2RefreshImpulseResponse(&jdsp->mEQ.instance.convState,
		buildTarget, eqFil, eqFil, jdsp->mEQ.instance.filterLen);
	eq_active_store(jdsp, buildTarget);
	jdsp->mEQ.convSwapProc = eq_counter_load(&jdsp->mEQ.convProcCount);
	return 1;
}

void MultimodalEqualizerConstructor(JamesDSPLib *jdsp)
{
	/* [PATCHED-AuraDSP P-110] 同 jdspController：构造时复位全局门。 */
	/* [RV22 B-11] 单实例测试假设：entered=1 无法区分残留与另一实例
	 * 在途，构造清门为 L-5 契约（同进程重建不卡死），多实例并发
	 * 构造会放行在途门——竞态测试须单实例串行。 */
	auraEqTestGate = 0;
	auraEqTestGateEntered = 0;
	double freqAx[NUMPTS] = { 25.0, 40.0, 63.0, 100.0, 160.0, 250.0, 400.0, 630.0, 1000.0, 1600.0, 2500.0, 4000.0, 6300.0, 10000.0, 16000.0 };
	memcpy(jdsp->mEQ.freq + 1, freqAx, NUMPTS * sizeof(double));
	/* [PATCHED-AuraDSP P-007] 原先硬编码 24000.0，在 44.1kHz 下超过 Nyquist(22050)。
	 * 改为按实际采样率的 Nyquist 取值。 */
	jdsp->mEQ.freq[NUMPTS + 1] = (double)jdsp->fs * 0.5;
	memset(jdsp->mEQ.z1_AL, 0, sizeof(jdsp->mEQ.z1_AL));
	memset(jdsp->mEQ.z2_AL, 0, sizeof(jdsp->mEQ.z2_AL));
	memset(jdsp->mEQ.z1_AR, 0, sizeof(jdsp->mEQ.z1_AR));
	memset(jdsp->mEQ.z2_AR, 0, sizeof(jdsp->mEQ.z2_AR));
	initIerper(&jdsp->mEQ.pch1, NUMPTS + 2);
	initIerper(&jdsp->mEQ.pch2, NUMPTS + 2);
	jdsp->mEQ.instance.filterLen = InitArbitraryEq(&jdsp->mEQ.instance.coeffGen, 0);
	FFTConvolver2x2Init(&jdsp->mEQ.instance.convState);
	FFTConvolver2x2Init(&jdsp->mEQ.conv);
	FFTConvolver2x2Init(&jdsp->mEQ.convB);
	jdsp->mEQ.activeConv = &jdsp->mEQ.conv;
	jdsp->mEQ.convProcCount = 0;
	jdsp->mEQ.convSwapProc = -2;
	jdsp->mEQ.convInFlight = 0;
	/* [PATCHED-AuraDSP P-072] IIR 影子集初始状态：A 集为活动集，
	 * B 集镜像 A 集的初始标量，系数全零（sec 全零 = 无滤波）。 */
	memset(jdsp->mEQ.c1S, 0, sizeof(jdsp->mEQ.c1S));
	memset(jdsp->mEQ.c2S, 0, sizeof(jdsp->mEQ.c2S));
	memset(jdsp->mEQ.d0S, 0, sizeof(jdsp->mEQ.d0S));
	memset(jdsp->mEQ.d1S, 0, sizeof(jdsp->mEQ.d1S));
	memset(jdsp->mEQ.secS, 0, sizeof(jdsp->mEQ.secS));
	jdsp->mEQ.overallGainS = jdsp->mEQ.overallGain;
	jdsp->mEQ.nSecS = jdsp->mEQ.nSec;
	memset(jdsp->mEQ.c1T, 0, sizeof(jdsp->mEQ.c1T));
	memset(jdsp->mEQ.c2T, 0, sizeof(jdsp->mEQ.c2T));
	memset(jdsp->mEQ.d0T, 0, sizeof(jdsp->mEQ.d0T));
	memset(jdsp->mEQ.d1T, 0, sizeof(jdsp->mEQ.d1T));
	memset(jdsp->mEQ.secT, 0, sizeof(jdsp->mEQ.secT));
	jdsp->mEQ.overallGainT = jdsp->mEQ.overallGain;
	jdsp->mEQ.nSecT = jdsp->mEQ.nSec;
	jdsp->mEQ.iirActive = 0;
	jdsp->mEQ.iirPendingSet = 0;
	jdsp->mEQ.iirRtSet = 0;
	jdsp->mEQ.iirSwapProc = -2;
	jdsp->mEQ.iirPending = 0;
	float *kDelta = (float*)malloc(jdsp->mEQ.instance.filterLen * sizeof(float));
	if (kDelta)
	{
		memset(kDelta, 0, jdsp->mEQ.instance.filterLen * sizeof(float));
		kDelta[0] = 1.0f;
		FFTConvolver2x2LoadImpulseResponse(&jdsp->mEQ.instance.convState, (unsigned int)jdsp->blockSize, kDelta, kDelta, jdsp->mEQ.instance.filterLen);
		FFTConvolver2x2LoadImpulseResponse(&jdsp->mEQ.conv, (unsigned int)jdsp->blockSize, kDelta, kDelta, jdsp->mEQ.instance.filterLen);
		FFTConvolver2x2LoadImpulseResponse(&jdsp->mEQ.convB, (unsigned int)jdsp->blockSize, kDelta, kDelta, jdsp->mEQ.instance.filterLen);
		free(kDelta);
	}
}
void MultimodalEqualizerDestructor(JamesDSPLib *jdsp)
{
	freeIerper(&jdsp->mEQ.pch1);
	freeIerper(&jdsp->mEQ.pch2);
	EqNodesFree(&jdsp->mEQ.instance.coeffGen);
	FFTConvolver2x2Free(&jdsp->mEQ.instance.convState);
	FFTConvolver2x2Free(&jdsp->mEQ.conv);
	FFTConvolver2x2Free(&jdsp->mEQ.convB);
}
void HSHOResponse(double fs, double fc, unsigned int filterOrder, double gain, double overallGainDb, unsigned int queryPts, double *dispFreq, double *cplxRe, double *cplxIm)
{
	unsigned int L = filterOrder >> 1;
	double *sRe = (double *)malloc(queryPts * sizeof(double));
	double *sIm = (double *)malloc(queryPts * sizeof(double));
	double *s2Re = (double *)malloc(queryPts * sizeof(double));
	double *s2Im = (double *)malloc(queryPts * sizeof(double));
	for (unsigned int j = 0; j < queryPts; j++)
	{
		double digw = dispFreq[j] / fs * 2.0 * M_PI;
		sRe[j] = cos(digw);
		sIm[j] = sin(digw);
		s2Re[j] = sRe[j] * sRe[j] - sIm[j] * sIm[j];
		s2Im[j] = sRe[j] * sIm[j] + sIm[j] * sRe[j];
	}
	double Dw = M_PI * (0.5 - fc / fs);
	double GB = (1.0 / sqrt(2.0)) * gain;
	double G = pow(10.0, gain / 20.0);
	double overallGain = pow(10.0, overallGainDb / 20.0);
	if (G == 1.0)
		goto scalar_gain;
	GB = pow(10.0, GB / 20.0);
	double gR;
	if (fabs(GB * GB - 1) < DBL_EPSILON)
		gR = 0.0;
	else
		gR = (G * G - GB * GB) / (GB * GB - 1);
	double reci1Ord = 1.0 / filterOrder;
	double ratOrd = pow(gR, reci1Ord);
	double sDw = sin(Dw);
	double sDw2 = sDw * sDw;
	double cDw = cos(Dw);
	double cDw2 = cDw * cDw;
	double ratRO = pow(gR, 1.0 / (2 * filterOrder));
	double g2reO = pow(G, 2.0 * reci1Ord);
	double gP1 = pow(G, 1.0 / filterOrder);
	double t2 = 2 * g2reO * sDw2;
	double t4 = cDw2 * ratOrd;
	double t5 = 2 * cDw2 * ratOrd;
	double t8 = cDw2 * ratOrd;
	double t10 = g2reO * sDw2;
	double t11 = 2 * sDw2;
	double t12 = 2 * t8;
	double t13 = 2 * gP1 * cDw * sDw * ratRO;
	double t14 = g2reO * sDw2 + cDw2 * ratOrd;
	double t15 = 2 * cDw * sDw * ratRO;
	double t16 = sDw2 + cDw2 * ratOrd;
	for (unsigned int i = 0; i < L; i++)
	{
		double si = sin((2 * (i + 1) - 1.0) * M_PI / (2.0 * filterOrder));
		double t6 = t13 * si;
		double t1 = t14 - t6;
		double t9 = t15 * si;
		double t7 = t16 - t9;
		for (unsigned int j = 0; j < queryPts; j++)
		{
			double k1Re = (t1 - t2 * sRe[j] + t5 * sRe[j] + t10 * s2Re[j] + t4 * s2Re[j] + t6 * s2Re[j]);
			double k1Im = (-t2 * sIm[j] + t5 * sIm[j] + t10 * s2Im[j] + t4 * s2Im[j] + t6 * s2Im[j]);
			double k2Re = (t7 + s2Re[j] * sDw2 - t11 * sRe[j] + s2Re[j] * t8 + sRe[j] * t12 + s2Re[j] * t9);
			double k2Im = (s2Im[j] * sDw2 - t11 * sIm[j] + s2Im[j] * t8 + sIm[j] * t12 + s2Im[j] * t9);
			double cplx2Re, cplx2Im;
			cdivid(k1Re, k1Im, k2Re, k2Im, &cplx2Re, &cplx2Im);
			complexMultiplication(cplxRe[j], cplxIm[j], cplx2Re, cplx2Im, &cplxRe[j], &cplxIm[j]);
		}
	}
	free(sRe);
	free(sIm);
	free(s2Re);
	free(s2Im);
scalar_gain:
	for (unsigned int j = 0; j < queryPts; j++)
	{
		cplxRe[j] *= overallGain;
		cplxIm[j] *= overallGain;
	}
}
unsigned int HSHOSVF(double fs, double fc, unsigned int filterOrder, double gain, double overallGainDb, float *c1, float *c2, float *d0, float *d1, float *overallGain)
{
	*overallGain = (float)pow(10.0, overallGainDb / 20.0);
	if (fabs(gain) < 8.0 * DBL_EPSILON)
		return 0;
	unsigned int L = filterOrder >> 1;
	double Dw = M_PI * (fc / fs - 0.5);
	double GB = pow(10.0, ((1.0 / sqrt(2.0)) * gain / 20.0));
	double G = pow(10.0, gain / 20.0);
	double gR = (G * G - GB * GB) / (GB * GB - 1);
	double reci1Ord = 1.0 / filterOrder;
	double ratOrd = pow(gR, reci1Ord);
	double ntD = tan(Dw);
	double ntD2 = ntD * ntD;
	double stD = sin(Dw);
	double ctD = cos(Dw);
	double ratRO = pow(gR, 1.0 / (2 * filterOrder));
	double gP1 = pow(G, 1.0 / filterOrder);
	double gP2 = pow(G, 2.0 / filterOrder);
	for (unsigned int i = 0; i < L; i++)
	{
		double si = sin((2 * (i + 1) - 1.0) * M_PI / (2.0 * filterOrder));
		c1[i] = (float)(2.0 - 2.0 * (ntD2 - ratOrd) / (ntD2 + ratOrd - 2.0 * ratRO * ntD * si));
		c2[i] = (float)((ratRO * ctD) / (ratRO * ctD - si * stD));
		d0[i] = (float)((ratOrd + gP2 * ntD2 - 2.0 * gP1 * ratRO * ntD * si) / (ntD2 + ratOrd - 2.0 * ratRO * ntD * si));
		d1[i] = (float)((ratRO * ctD - gP1 * si * stD) / (ratRO * ctD - si * stD));
	}
	return L;
}
double reverseProjectX(double pos, double MIN_FREQ, double MAX_FREQ)
{
	double minPos = log(MIN_FREQ);
	double maxPos = log(MAX_FREQ);
	return exp(pos * (maxPos - minPos) + minPos);
}
void MultimodalEqualizerAxisInterpolation(JamesDSPLib *jdsp, int interpolationMode, int operatingMode, double *freqAx, double *gaindB)
{
	memcpy(jdsp->mEQ.freq + 1, freqAx, NUMPTS * sizeof(double));
	memcpy(jdsp->mEQ.gain + 1, gaindB, NUMPTS * sizeof(double));
	/* [PATCHED-AuraDSP P-063] 包含第 15 个输入点；Nyquist 端点随后继承其钳位值。 */
	for (int i = 1; i <= NUMPTS; i++)
	{
		if (jdsp->mEQ.gain[i] < -64.0)
			jdsp->mEQ.gain[i] = -64.0;
		if (jdsp->mEQ.gain[i] > 64.0)
			jdsp->mEQ.gain[i] = 64.0;
	}
	jdsp->mEQ.freq[0] = 0.0;
	jdsp->mEQ.gain[0] = jdsp->mEQ.gain[1];
	/* [PATCHED-AuraDSP P-007] 同上，按实际采样率的 Nyquist 而非硬编码 24k。 */
	jdsp->mEQ.freq[NUMPTS + 1] = (double)jdsp->fs * 0.5;
	jdsp->mEQ.gain[NUMPTS + 1] = jdsp->mEQ.gain[NUMPTS];
	/* [PATCHED-AuraDSP P-072] 先重试上次延后的 IIR 发布。 */
	eq_publish_iir(jdsp);
	if (!operatingMode)
	{
		float *eqFil;
		if (!interpolationMode)
		{
			pchip(&jdsp->mEQ.pch1, jdsp->mEQ.freq, jdsp->mEQ.gain, NUMPTS + 2, 1, 1);
			eqFil = InterpolatingEqMinimumPhase(&jdsp->mEQ.instance.coeffGen, (float)jdsp->fs, (void *)(&jdsp->mEQ.pch1));
		}
		else
		{
			makima(&jdsp->mEQ.pch2, jdsp->mEQ.freq, jdsp->mEQ.gain, NUMPTS + 2, 1, 1);
			eqFil = InterpolatingEqMinimumPhase(&jdsp->mEQ.instance.coeffGen, (float)jdsp->fs, (void *)(&jdsp->mEQ.pch2));
		}
		/* [PATCHED-AuraDSP P-064] 只重建非活动影子槽；停流时靠 inFlight==0 放行。 */
		if (!eq_refresh_fir(jdsp, eqFil))
			jdsp->equalizerForceRefresh = 1;
	}
	else
	{
		double *freq = jdsp->mEQ.freq + 1;
		double *gains = jdsp->mEQ.gain + 1;
		int order;
		if (operatingMode == 1)
			order = 4;
		else if (operatingMode == 2)
			order = 6;
		else if (operatingMode == 3)
			order = 8;
		else if (operatingMode == 4)
			order = 10;
		else
			order = 12;
		int nSec = order >> 1;
		if (nSec > MAXSECTIONS)
		{
			order = MAXORDER;
			nSec = MAXSECTIONS;
		}
		jdsp->mEQ.order = order;
		/* [PATCHED-AuraDSP P-072] 只写非活动影子集（A/B 由 iirActive
		 * 决定），写满后置 iirPending 并尝试原子发布；RT 块内只读
		 * 活动集，控制线程的逐系数改写不再与 RT 逐样本读取相撞。 */
		/* P-090（T9）：三集安全选集。排除活动集；若 RT 在途，再排除它
		 * 本块实际载入的 iirRtSet。三集至多排除两个 ⇒ 必有安全集。 */
		const long activeSet = eq_iir_active_load(jdsp);
		const long rtSet = eq_iir_rt_load(jdsp);
		const long inFlight = eq_counter_load(&jdsp->mEQ.convInFlight);
		long target = -1;
		for (long s = 0; s < 3; ++s)
		{
			if (s == activeSet) continue;
			if (inFlight != 0 && s == rtSet) continue;
			target = s;
			break;
		}
		if (target < 0) return;   /* 结构上不可达（3 集）；防御性放弃本次更新 */
		float *c1sets[3] = { jdsp->mEQ.c1, jdsp->mEQ.c1S, jdsp->mEQ.c1T };
		float *c2sets[3] = { jdsp->mEQ.c2, jdsp->mEQ.c2S, jdsp->mEQ.c2T };
		float *d0sets[3] = { jdsp->mEQ.d0, jdsp->mEQ.d0S, jdsp->mEQ.d0T };
		float *d1sets[3] = { jdsp->mEQ.d1, jdsp->mEQ.d1S, jdsp->mEQ.d1T };
		char *secsets[3] = { jdsp->mEQ.sec, jdsp->mEQ.secS, jdsp->mEQ.secT };
		float *gainsets[3] = { &jdsp->mEQ.overallGain,
				       &jdsp->mEQ.overallGainS,
				       &jdsp->mEQ.overallGainT };
		int *nsecsets[3] = { &jdsp->mEQ.nSec, &jdsp->mEQ.nSecS,
				     &jdsp->mEQ.nSecT };
		float *tc1 = c1sets[target];
		float *tc2 = c2sets[target];
		float *td0 = d0sets[target];
		float *td1 = d1sets[target];
		char *tsec = secsets[target];
		float *tOverall = gainsets[target];
		*nsecsets[target] = nSec;
		/*double fs = 48000;
		double MIN_FREQ = 21;
		double MAX_FREQ = 20000;
		unsigned int nPts = 131072 / 2 + 1;
		double *dispFreq = (double *)malloc(nPts * sizeof(double));
		for (int i = 0; i < nPts; i++)
			dispFreq[i] = reverseProjectX(i / (double)(nPts - 1), MIN_FREQ, MAX_FREQ);
		double *cplxRe = (double *)malloc(nPts * sizeof(double));
		double *cplxIm = (double *)malloc(nPts * sizeof(double));
		for (int i = 0; i < nPts; i++)
		{
			cplxRe[i] = 1;
			cplxIm[i] = 0;
		}*/
		for (int i = 0; i < NUMPTS - 1; i++)
		{
			double dB = gains[i + 1] - gains[i];
			double designFreq;
			if (i)
				designFreq = (freq[i + 1] + freq[i]) * 0.5;
			else
				designFreq = freq[i];
			double overallGain = i == 0 ? gains[i] : 0.0;
			//HSHOResponse(jdsp->fs, designFreq, order, dB, overallGain, nPts, dispFreq, cplxRe, cplxIm);
			if (i == 0)
				tsec[i] = (char)HSHOSVF(jdsp->fs, designFreq, order, dB, overallGain, tc1 + i * nSec, tc2 + i * nSec, td0 + i * nSec, td1 + i * nSec, tOverall);
			else
			{
				float dummy;
				tsec[i] = (char)HSHOSVF(jdsp->fs, designFreq, order, dB, overallGain, tc1 + i * nSec, tc2 + i * nSec, td0 + i * nSec, td1 + i * nSec, &dummy);
			}
			//printf("nSec: %d\n", tsec[i]);
		}
		jdsp->mEQ.iirPendingSet = target;
		jdsp->mEQ.iirPending = 1;
		eq_publish_iir(jdsp);
	}
	jdsp->mEQ.operatingMode = operatingMode;
	jdsp->mEQ.currentInterpolationMode = interpolationMode;
}
void MultimodalEqualizerEnable(JamesDSPLib *jdsp, char enable)
{
	/* [PATCHED-AuraDSP P-072] 延后的 IIR 发布在此重试（同 forceRefresh 口径）。 */
	eq_publish_iir(jdsp);
	if (jdsp->equalizerForceRefresh)
	{
		float *eqFil;
		if (!jdsp->mEQ.currentInterpolationMode)
		{
			pchip(&jdsp->mEQ.pch1, jdsp->mEQ.freq, jdsp->mEQ.gain, NUMPTS + 2, 1, 1);
			eqFil = InterpolatingEqMinimumPhase(&jdsp->mEQ.instance.coeffGen, (float)jdsp->fs, (void *)(&jdsp->mEQ.pch1));
		}
		else
		{
			makima(&jdsp->mEQ.pch2, jdsp->mEQ.freq, jdsp->mEQ.gain, NUMPTS + 2, 1, 1);
			eqFil = InterpolatingEqMinimumPhase(&jdsp->mEQ.instance.coeffGen, (float)jdsp->fs, (void *)(&jdsp->mEQ.pch2));
		}
		/* [PATCHED-AuraDSP P-064] 活动卷积器只读；刷新失败时保留待处理标志。 */
		if (eq_refresh_fir(jdsp, eqFil))
			jdsp->equalizerForceRefresh = 0;
	}
	if (enable)
		jdsp->equalizerEnabled = 1;
}
void MultimodalEqualizerDisable(JamesDSPLib *jdsp)
{
	jdsp->equalizerEnabled = 0;
}
void MultimodalEqualizerProcess(JamesDSPLib *jdsp, size_t n)
{
	eq_inflight_inc(&jdsp->mEQ.convInFlight);
	if (!jdsp->mEQ.operatingMode) {
		FFTConvolver2x2 *active = eq_active_load(jdsp);
		if (active && active->_initialized)
			FFTConvolver2x2Process(active, jdsp->tmpBuffer[0], jdsp->tmpBuffer[1], jdsp->tmpBuffer[0], jdsp->tmpBuffer[1], (unsigned int)n);
	}
	else
	{
		/* [PATCHED-AuraDSP P-072] 块首一次性载入活动集（系数指针、
		 * 步长、段数、总增益），块内只读该集；控制线程并发改写只落
		 * 在非活动影子集，发布经 iirActive 原子翻转在本块首生效。
		 * z1/z2 状态两集共享、按活动集步长索引（换代不清状态）。 */
		/* P-090（T9）：块首载入活动集并发布给控制侧；三集中只读本集。 */
		/* [PATCHED-AuraDSP P-106] RV18-ENG-08：载入→发布 rtSet→复核。
		 * 旧序两步之间被抢占时控制侧连发两次更新可改写本块集；复核
		 * 失败改读新集重发，通过后选集必排除 active+rtSet（seq_cst）。 */
		long set = eq_iir_active_load(jdsp);
		for (;;)
		{
			eq_iir_rt_store(jdsp, set);
			const long again = eq_iir_active_load(jdsp);
			if (again == set) break;
			set = again;
		}
		/* T9 test-only gate（生产恒 0）：让测试在 RT 已载入集合、样本
		 * 循环尚未开始时插入两次快速控制更新。 */
		aura_eq_test_gate_wait();
		const float *c1 = set == 0 ? jdsp->mEQ.c1
					  : set == 1 ? jdsp->mEQ.c1S
						     : jdsp->mEQ.c1T;
		const float *c2 = set == 0 ? jdsp->mEQ.c2
					  : set == 1 ? jdsp->mEQ.c2S
						     : jdsp->mEQ.c2T;
		const float *d0 = set == 0 ? jdsp->mEQ.d0
					  : set == 1 ? jdsp->mEQ.d0S
						     : jdsp->mEQ.d0T;
		const float *d1 = set == 0 ? jdsp->mEQ.d1
					  : set == 1 ? jdsp->mEQ.d1S
						     : jdsp->mEQ.d1T;
		const char *sec = set == 0 ? jdsp->mEQ.sec
					  : set == 1 ? jdsp->mEQ.secS
						     : jdsp->mEQ.secT;
		const int nSec = set == 0 ? jdsp->mEQ.nSec
					 : set == 1 ? jdsp->mEQ.nSecS
						    : jdsp->mEQ.nSecT;
		const float overallGain = set == 0
			? jdsp->mEQ.overallGain
			: set == 1 ? jdsp->mEQ.overallGainS
				   : jdsp->mEQ.overallGainT;
		for (size_t smp = 0; smp < n; smp++)
		{
			float x1 = jdsp->tmpBuffer[0][smp];
			float x2 = jdsp->tmpBuffer[1][smp];
			for (int i = 0; i < NUMPTS - 1; i++)
			{
				for (char j = 0; j < sec[i]; j++)
				{
					float y1 = x1 - jdsp->mEQ.z1_AL[i * nSec + j] - jdsp->mEQ.z2_AL[i * nSec + j];
					x1 = d0[i * nSec + j] * y1 + d1[i * nSec + j] * jdsp->mEQ.z1_AL[i * nSec + j] + jdsp->mEQ.z2_AL[i * nSec + j];
					jdsp->mEQ.z2_AL[i * nSec + j] = jdsp->mEQ.z2_AL[i * nSec + j] + c2[i * nSec + j] * jdsp->mEQ.z1_AL[i * nSec + j];
					jdsp->mEQ.z1_AL[i * nSec + j] = jdsp->mEQ.z1_AL[i * nSec + j] + c1[i * nSec + j] * y1;
					float y2 = x2 - jdsp->mEQ.z1_AR[i * nSec + j] - jdsp->mEQ.z2_AR[i * nSec + j];
					x2 = d0[i * nSec + j] * y2 + d1[i * nSec + j] * jdsp->mEQ.z1_AR[i * nSec + j] + jdsp->mEQ.z2_AR[i * nSec + j];
					jdsp->mEQ.z2_AR[i * nSec + j] = jdsp->mEQ.z2_AR[i * nSec + j] + c2[i * nSec + j] * jdsp->mEQ.z1_AR[i * nSec + j];
					jdsp->mEQ.z1_AR[i * nSec + j] = jdsp->mEQ.z1_AR[i * nSec + j] + c1[i * nSec + j] * y2;
				}
			}
jdsp->tmpBuffer[0][smp] = x1 * overallGain;
		jdsp->tmpBuffer[1][smp] = x2 * overallGain;
		}
	}
	eq_inflight_inc(&jdsp->mEQ.convProcCount);
	eq_inflight_dec(&jdsp->mEQ.convInFlight);
}
