#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <float.h>
#include <stdint.h>
#include "eel2/numericSys/codelet.h"
#include "eel2/ns-eel.h"
#include "../jdsp_header.h"

/* [PATCHED-AuraDSP P-085] compActive acquire/release publication.
 * [PATCHED-AuraDSP P-123] rateIdx: 0=工作率集 1=设备率集（双表）。 */
static FFTCompander *comp_active_load(JamesDSPLib *jdsp, int rateIdx, int ch)
{
	return (FFTCompander*)aura_ptr_load_acquire((void**)&jdsp->compActive[rateIdx][ch]);
}
static void comp_active_store(JamesDSPLib *jdsp, int rateIdx, int ch, FFTCompander *next)
{
	aura_ptr_store_release((void**)&jdsp->compActive[rateIdx][ch], next);
}
void JLimiterSetCoefficients(JamesDSPLib *jdsp, double thresholddB, double msRelease)
{
	if (msRelease < 1.5)
		msRelease = 1.5;
	jdsp->limiter.relCoef = (float)exp(-1000.0 / (msRelease * round((double)jdsp->fs)));
	jdsp->limiter.threshold = (float)pow(10.0, thresholddB / 20.0);
}
void JLimiterInit(JamesDSPLib *jdsp)
{
	jdsp->limiter.envOverThreshold = 0.0f;
}
#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif
float map(float x, float in_min, float in_max, float out_min, float out_max)
{
	return (x - in_min) * (out_max - out_min) / (in_max - in_min) + out_min;
}
#include "../generalDSP/spectralInterpolatorFloat.h"
static size_t choose(float *a, float *b, size_t src1, size_t src2)
{
	return (*b >= *a) ? src2 : src1;
}
static size_t fast_upper_bound4(float *vec, size_t n, float *value)
{
	size_t size = n;
	size_t low = 0;
	while (size >= 8)
	{
		size_t half = size / 2;
		size_t other_half = size - half;
		size_t probe = low + half;
		size_t other_low = low + other_half;
		size = half;
		low = choose(&vec[probe], value, low, other_low);

		half = size / 2;
		other_half = size - half;
		probe = low + half;
		other_low = low + other_half;
		size = half;
		low = choose(&vec[probe], value, low, other_low);

		half = size / 2;
		other_half = size - half;
		probe = low + half;
		other_low = low + other_half;
		size = half;
		low = choose(&vec[probe], value, low, other_low);
	}
	while (size > 0) {
		size_t half = size / 2;
		size_t other_half = size - half;
		size_t probe = low + half;
		size_t other_low = low + other_half;
		size = half;
		low = choose(&vec[probe], value, low, other_low);
	}
	return low;
}
static inline float lerp1DNoExtrapo(float val, float *x, float *y, int n)
{
	if (val <= x[0])
		return y[0];
	if (val >= x[n - 1])
		return y[n - 1];
	size_t j = fast_upper_bound4(x, n, &val);
	return ((val - x[j - 1]) / (x[j] - x[j - 1])) * (y[j] - y[j - 1]) + y[j - 1]; // Interpolation
}
void printMatrixFile(char *filename, double *mat, int rows, int cols)
{
	int i, j;
	FILE *fp = fopen(filename, "wb");
	for (i = 0; i < rows; i++)
	{
		for (j = 0; j < cols; j++)
			fprintf(fp, "%1.14lf,", mat[i * cols + j]);
		fprintf(fp, "\n");
	}
	fclose(fp);
}
#ifndef min
#define min(a,b) (((a)<(b))?(a):(b))
#endif
#ifndef max
#define max(a,b) (((a)>(b))?(a):(b))
#endif
void gammatoneAP(double fc, double fs, int n, double bwERB, double *bReal, double *bImag, double *aRe, double *aIm, double *delay, double *postGain)
{
	// One ERB value in Hz at this centre frequency
	double ERBHz = 24.7 + 0.108 * fc;
	// Bandwidth of the filter in Hertz
	double bwHz = bwERB * ERBHz;
	// This is when the function peaks
	*delay = (n - 1.0) / (2.0 * M_PI * bwHz);
	double btmp = pow(1.0 - exp(-2.0 * M_PI * bwHz / fs), (double)n);
	double tmpRe = -2.0 * M_PI * bwHz / fs;
	double tmpIm = -2.0 * M_PI * fc / fs;
	double atildeRe, atildeIm;
	cplxexp(tmpRe, tmpIm, &atildeRe, &atildeIm);
	double bRe, bIm;
	tmpRe = 0.0;
	tmpIm = 2 * M_PI * fc * *delay;
	cplxexp(tmpRe, tmpIm, &bRe, &bIm);
	bRe = bRe * btmp;
	bIm = bIm * btmp;
	aRe[0] = 1.0; aIm[0] = 0.0;
	for (int j = 1; j < n + 1; j++)
	{
		aRe[j] = 0.0;
		aIm[j] = 0.0;
	}
	double *tRe = (double *)malloc(n * sizeof(double));
	double *tIm = (double *)malloc(n * sizeof(double));
	// Repeat the pole n times, and expand the polynomial
	// a = poly(atilde*ones(1,n));
	for (int j = 0; j < n; j++)
	{
		for (int i = 0; i < j + 1; i++)
			complexMultiplication(atildeRe, atildeIm, aRe[i], aIm[i], &tRe[i], &tIm[i]);
		for (int i = 0; i < j + 1; i++)
		{
			aRe[i + 1] = aRe[i + 1] - tRe[i];
			aIm[i + 1] = aIm[i + 1] - tIm[i];
		}
	}
	free(tRe);
	free(tIm);
	double maxV = max(fabs(bRe), fabs(bIm));
	if (maxV < ((double)FLT_EPSILON))
	{
		*bReal = bRe / maxV * ((double)FLT_EPSILON);
		*bImag = bIm / maxV * ((double)FLT_EPSILON);
		*postGain = maxV / ((double)FLT_EPSILON);
	}
	else
	{
		*bReal = bRe;
		*bImag = bIm;
		*postGain = 1.0;
	}
}
void gammatoneAPFirstOrder(double fc, double fs, double bwERB, float *bRe, float *aRe, float *aIm)
{
	double bwHz = bwERB * (24.7 + 0.108 * fc);
	*bRe = (float)(1.0 - exp(-2.0 * M_PI * bwHz / fs));
	double atildeRe, atildeIm;
	cplxexp(-2.0 * M_PI * bwHz / fs, -2.0 * M_PI * fc / fs, &atildeRe, &atildeIm);
	*aRe = (float)(-atildeRe);
	*aIm = (float)(-atildeIm);
}
const float freq4Points[6] = { 0, 200, 1200, 3000, 10000, 24000 };
const float asnr4Points[6] = { 25, 17, 16, 15, 14, 25 };
const float wtNPoints[6] = { 0, 15, 23, 28, 40, 70 };
const float pspri = 0.9; // prior speech probability [0.5] (18)
#define MIN(a, b) (((a)<(b))?(a):(b))
#define MAX(a, b) (((a)>(b))?(a):(b))
static float db2mag2(float db)
{
	return powf(10.0f, db / 20.0f);
}
static float mag2db(float mag)
{
	return 20.0f * log10f(mag + 1e-5f);
}
/* [PATCHED-AuraDSP P-069] 线性与 dB 处理路径共享的真实阈值/比率增益律。 */
float CompressorDetectorGainDb(const FFTCompander *cm, unsigned int idx,
                               float detectorDb)
{
	float thresholdDb = cm->thresholdDb;
	float ratio = cm->ratio;
	float kneeDb = cm->kneeDb;
	/* RV27-F-04：逐段权重功能取消，经典/多段统一按标准压制 -1.0 处理；
	 * DREmult 仍保留供曲线/平滑参数计算，但不再进入增益律。 */
	float bandWeight = -1.0f;
	/* [PATCHED-AuraDSP P-097] P2 真多段：按段 threshold/ratio/knee，mute/disable/非 solo 段直通。 */
	if (cm->mbEnabled) {
		const int b = CompressorBandIndex(cm, idx);
		const CompBandParams *bp = &cm->bands[b];
		if (!bp->enable || bp->mute || (cm->bandAnySolo && !bp->solo)) return 0.0f;
		thresholdDb = bp->thresholdDb;
		ratio = bp->ratio;
		kneeDb = bp->kneeDb;
	}
	const float overDb = detectorDb - thresholdDb;
	/* [PATCHED-AuraDSP P-092] 软拐点：kneeDb=0 时逐值走旧硬拐点路径；
	 * knee>0 时在 [thr-knee/2, thr+knee/2] 内二次过渡，边界与外侧连续。 */
	const float knee = kneeDb > 0.0f ? kneeDb : 0.0f;
	const float k = 1.0f - 1.0f / ratio;
	float grBase;
	if (knee <= 0.0f) {
		if (overDb <= 0.0f) return 0.0f;
		grBase = overDb * k;
	} else {
		const float half = 0.5f * knee;
		if (overDb <= -half) return 0.0f;
		if (overDb >= half) {
			grBase = overDb * k;
		} else {
			const float t = overDb + half;
			grBase = (t * t) / (2.0f * knee) * k;
		}
	}
	float gainDb = grBase * bandWeight;
	if (gainDb > cm->headRoomdB) gainDb = cm->headRoomdB;
	return gainDb;
}
static inline float processfftComp(const FFTCompander *comp, unsigned int idx, float detectorDb)
{
	const float wet = db2mag2(CompressorDetectorGainDb(comp, idx, detectorDb));
	if (comp->mix >= 1.0f) return wet;
	return (1.0f - comp->mix) + comp->mix * wet;
}
static inline float processfftCompdB(const FFTCompander *comp, unsigned int idx, float detectorDb)
{
	const float wetDb = CompressorDetectorGainDb(comp, idx, detectorDb);
	if (comp->mix >= 1.0f) return wetDb;
	if (comp->mix <= 0.0f) return 0.0f;
	const float blended = (1.0f - comp->mix) + comp->mix * db2mag2(wetDb);
	return mag2db(blended);
}

/* [PATCHED-AuraDSP P-094] Attack/Release 双系数包络：上升用 attack，
 * 下降用 release。Attack/Release 相等时与旧单一 fgt_fac 完全一致。 */
static inline float comp_env_step(float cur, float target, float attackFac,
                                  float releaseFac)
{
	const float fac = target > cur ? attackFac : releaseFac;
	return cur + fac * (target - cur);
}

static inline float comp_env_step_for(const FFTCompander *cm, unsigned int idx,
                                      float cur, float target)
{
	if (cm->mbEnabled) {
		const int b = CompressorBandIndex(cm, idx);
		const CompBandParams *bp = &cm->bands[b];
		return comp_env_step(cur, target, bp->attackFac, bp->releaseFac);
	}
	return comp_env_step(cur, target, cm->attack_fac, cm->release_fac);
}

static inline float comp_time_fac(float timeSec, float rate)
{
	if (timeSec <= 0.0f || rate <= 0.0f) return 1.0f;
	return (float)(1.0 - exp(-1.0 / (timeSec * rate)));
}

/* [PATCHED-AuraDSP P-098] P2 真多段：CWT/STFT 的小网格 idx 是 octaveSmooth 的
 * 归一化位置 lv1[idx]，真实频率 = lv1 * procUpTo * fs / fftLen（纠正按线性率
 * 换算把 60Hz 映射到 1.7kHz 的整段错位）。
 * [PATCHED-AuraDSP P-099] 96k 订正：lv1 按 xLim=procUpTo 归一化，换算要用
 * procUpTo 而不是 fs/2（96k 下 procUpTo 只有 halfLen 的一半，否则频段折半）。
 * 以下为 noGrid 回退口径：CWT/STFT 的 DREmult 网格频率 = idx * fs/fftLen * 0.25；
 * ovpCount=8 时恰为 spectralRate/32。不能直接用 spectralRate（那会把 60Hz 映射到
 * 1.7kHz，P2 真多段会整段错位）。tf=3 的 Gammatone 用 gmtFreq。 */
static inline float comp_bin_freq(const FFTCompander *cm, unsigned int idx)
{
	if (cm->tfresolution >= 3 && idx < DYN_BANDS_GAMMATONE)
		return cm->gmtFreq[idx];
	if (!cm->noGridDownsampling && cm->octaveSmooth) {
		unsigned int lpLen = *((unsigned int *)(cm->octaveSmooth +
		                     sizeof(unsigned int) + sizeof(float)));
		const float *lv1 = (const float *)(cm->octaveSmooth +
		                     sizeof(unsigned int) + sizeof(float) +
		                     sizeof(unsigned int) + (lpLen << 1) * sizeof(unsigned int) +
		                     lpLen * sizeof(float));
		if (idx < lpLen + 3 && cm->ovpCount > 0) {
			const float fs = cm->spectralRate * (float)cm->fftLen /
			                 (float)cm->ovpCount;
			/* lv1 按 xLim=procUpTo 归一化；实际 bin = lv1*procUpTo，
			 * Hz = bin * fs/fftLen。不能乘 fs/2：96k 下 procUpTo 只有
			 * halfLen 的一半，会把频段整体折半。 */
			return lv1[idx] * (float)cm->procUpTo * fs / (float)cm->fftLen;
		}
	}
	/* [PATCHED-AuraDSP P-119] L-2（2026-12-22）noGrid 回退与 DREmultUniform 的线性网格同式：
	 * idx * fs/fftLen * 0.25 = idx * spectralRate/32（ovpCount=8）。
	 * 真实 noGrid 路径由 FFTCompanderSetavgBW 的 fcLen==0 触发。 */
	return (float)idx * cm->spectralRate / 32.0f;
}

 /* [PATCHED-AuraDSP P-095/P-100] 检波侧链高通：只衰减低频检波电平，
  * 主音频路径不变；L-1 连续幅频（六阶）见下方 comp_detector_db。 */
/* [PATCHED-AuraDSP P-107] RV18-ENG-11：包络 oldBuf 存真实电平，
 * scHpf 衰减只作用于读数（processfftComp 入口）。旧写法把衰减后
 * dB 存进包络，切换 scHpf 后恢复被 attack/release 绑架（最长
 * 0.5s 欠/多触发）；恒定衰减下新旧轨迹逐值一致。 */
static inline float comp_detector_db(const FFTCompander *cm, unsigned int idx,
                                     float detectorDb)
{
	if (cm->scHpf <= 0.0f) return detectorDb;
	const float fc = cm->scHpf;
	/* [PATCHED-AuraDSP P-118] L-1（2026-12-22）连续六阶侧链（幅度六次方）：fc 处 -18 dB，不再有
	 * 97 dB 硬门阶跃；f=0 仍由 mag2db 的 floor 降到 -100 dB。 */
	if (idx < HALFWNDLEN_DRS)
	{
		const float outDb = detectorDb + cm->scHpfDb[idx];
		return outDb;
	}
	const float f = comp_bin_freq(cm, idx);
	const float q = (f * f) / (f * f + fc * fc);
	const float w = q * q * q;
	return detectorDb + mag2db(w);
}

/* [PATCHED-AuraDSP P-118] L-3（2026-12-22）在控制线程提交参数/拓扑时预计算逐 bin 衰减；
 * RT 的 comp_detector_db 只查表，不再每 band/每样本 sqrtf+log10f。 */
static void comp_rebuild_sc_hpf_table(FFTCompander *cm)
{
	const float fc = cm->scHpf;
	for (unsigned int i = 0; i < HALFWNDLEN_DRS; ++i)
	{
		if (fc <= 0.0f)
		{
			cm->scHpfDb[i] = 0.0f;
			continue;
		}
		const float f = comp_bin_freq(cm, i);
		const float q = (f * f) / (f * f + fc * fc);
		const float w = q * q * q;
		cm->scHpfDb[i] = mag2db(w);
	}
	/* [PATCHED-AuraDSP P-122] 同批预计算 bin→段号。freq2 在 Commit
	 * 的 cpy 段之后才定稿，调用方须在 cpy 后再调本函数（见 Commit）。 */
	for (unsigned int i = 0; i < HALFWNDLEN_DRS; ++i)
	{
		const float f = comp_bin_freq(cm, i);
		int b = 6;
		for (int k = 0; k < 7; ++k)
			if (f <= cm->freq2[k + 1]) { b = k; break; }
		cm->bandIndex[i] = (unsigned char)b;
	}
	cm->bandIndexValid = 1;
}

/* [PATCHED-AuraDSP P-096/P-098/P-099] P2 真多段：把 bin/频带号映射到 7 段之一。
 * freq2[1..7] 为升序上边界；FFT 路径按 bin 间隔，Gammatone 用 gmtFreq。 */
int CompressorBandIndex(const FFTCompander *cm, unsigned int idx)
{
	if (!cm) return 6;
	/* [PATCHED-AuraDSP P-122] 查表优先；未建表/越界回落现算。 */
	if (cm->bandIndexValid && idx < HALFWNDLEN_DRS) return cm->bandIndex[idx];
	const float f = comp_bin_freq(cm, idx);
	for (int b = 0; b < 7; ++b)
		if (f <= cm->freq2[b + 1]) return b;
	return 6;
}
void getwndDBL(double *wnd, unsigned int m, unsigned int n, char *mode)
{
	unsigned int i;
	double x;
	if (!strcmp(mode, "hann"))
	{
		for (i = 0; i < m; i++)
		{
			x = i / (double)(n - 1);
			wnd[i] = (double)(0.5 - 0.5 * cos(2 * M_PI * x));
		}
	}
	else if (!strcmp(mode, "hamming"))
	{
		for (i = 0; i < m; i++)
		{
			x = i / (double)(n - 1);
			wnd[i] = (double)(0.54 - 0.46 * cos(2 * M_PI * x));
		}
	}
	else if (!strcmp(mode, "blackman"))
	{
		for (i = 0; i < m; i++)
		{
			x = i / (double)(n - 1);
			wnd[i] = (double)(0.42 - 0.5 * cos(2 * M_PI * x) + 0.08 * cos(4 * M_PI * x));
		}
	}
	else if (!strcmp(mode, "flattop"))
	{
		double a0 = 0.21557895;
		double a1 = 0.41663158;
		double a2 = 0.277263158;
		double a3 = 0.083578947;
		double a4 = 0.006947368;
		for (i = 0; i < m; i++)
		{
			x = i / (double)(n - 1);
			wnd[i] = (double)(a0 - a1 * cos(2 * M_PI * x) + a2 * cos(4 * M_PI * x) - a3 * cos(6 * M_PI * x) + a4 * cos(8 * M_PI * x));
		}
	}
}
void genWndDBL(double *wnd, unsigned int N, char *type)
{
	unsigned int plus1 = N + 1;
	unsigned int half;
	unsigned int i;
	if (plus1 % 2 == 0)
	{
		half = plus1 / 2;
		getwndDBL(wnd, half, plus1, type);
		for (i = 0; i < half - 1; i++)
			wnd[i + half] = wnd[half - i - 1];
	}
	else
	{
		half = (plus1 + 1) / 2;
		getwndDBL(wnd, half, plus1, type);
		for (i = 0; i < half - 2; i++)
			wnd[i + half] = wnd[half - i - 2];
	}
}
#include "info.h"
/* [PATCHED-AuraDSP P-034] 支持单声道 isMono 优化（跳过右通道 50% 计算） */
static inline void conjugatePadFilteringDepad(FFTCompander *cm)
{
	unsigned int i;
	const int nch = cm->isMono ? 1 : 2;
	for (int c = 0; c < nch; ++c)
	{
		for (i = 0; i < cm->prepad; ++i)
		{
			cm->specHannReal[c][cm->prepad - i - 1] = cm->specHannReal[c][cm->prepad + i + 1];
			cm->specHannImag[c][cm->prepad - i - 1] = -cm->specHannImag[c][cm->prepad + i + 1];
		}
		for (i = 0; i < cm->pospad - 1; ++i)
		{
			cm->specHannReal[c][cm->prepad + cm->halfLen + cm->pospad - i - 2] = cm->specHannReal[c][cm->prepad + cm->halfLen - cm->pospad + i];
			cm->specHannImag[c][cm->prepad + cm->halfLen + cm->pospad - i - 2] = -cm->specHannImag[c][cm->prepad + cm->halfLen - cm->pospad + i];
		}
	}
	// LTV Gaussian
	cplx z1[2], z2[2], o[2], st[2];
	for (int c = 0; c < nch; ++c) { z1[c].real = z1[c].imag = 0; z2[c].real = z2[c].imag = 0; }
	for (i = 0; i < cm->prepad + cm->halfLen + cm->pospad - 1; i++)
	{
		for (int c = 0; c < nch; ++c)
		{
			o[c].real = cm->specHannReal[c][i] - z1[c].real - z2[c].real;
			o[c].imag = cm->specHannImag[c][i] - z1[c].imag - z2[c].imag;
			st[c].real = cm->gauss_c2[i] * z1[c].real;
			st[c].imag = cm->gauss_c2[i] * z1[c].imag;
			cm->tmp[c][i].real = cm->gauss_b[i] * o[c].real + 2 * st[c].real + z2[c].real;
			cm->tmp[c][i].imag = cm->gauss_b[i] * o[c].imag + 2 * st[c].imag + z2[c].imag;
			z2[c].real = z2[c].real + st[c].real;
			z2[c].imag = z2[c].imag + st[c].imag;
			z1[c].real = z1[c].real + cm->gauss_c1[i] * o[c].real;
			z1[c].imag = z1[c].imag + cm->gauss_c1[i] * o[c].imag;
		}
	}
	for (int c = 0; c < nch; ++c) { z1[c].real = z1[c].imag = 0; z2[c].real = z2[c].imag = 0; }
	for (i = cm->prepad + cm->halfLen + cm->pospad - 1; i-- > 0; )
	{
		for (int c = 0; c < nch; ++c)
		{
			o[c].real = cm->tmp[c][i].real - z1[c].real - z2[c].real;
			o[c].imag = cm->tmp[c][i].imag - z1[c].imag - z2[c].imag;
			st[c].real = cm->gauss_c2[i] * z1[c].real;
			st[c].imag = cm->gauss_c2[i] * z1[c].imag;
			cm->specHannReal[c][i] = cm->gauss_b[i] * o[c].real + 2 * st[c].real + z2[c].real;
			cm->specHannImag[c][i] = cm->gauss_b[i] * o[c].imag + 2 * st[c].imag + z2[c].imag;
			z2[c].real = z2[c].real + st[c].real;
			z2[c].imag = z2[c].imag + st[c].imag;
			z1[c].real = z1[c].real + cm->gauss_c1[i] * o[c].real;
			z1[c].imag = z1[c].imag + cm->gauss_c1[i] * o[c].imag;
		}
	}
	for (int c = 0; c < nch; ++c)
	{
		for (i = cm->prepad; i < cm->prepad + cm->halfLen; ++i)
		{
			cm->specHannReal[c][i - cm->prepad] = cm->specHannReal[c][i] * cm->corrF[i - cm->prepad];
			cm->specHannImag[c][i - cm->prepad] = cm->specHannImag[c][i] * cm->corrF[i - cm->prepad];
		}
		cm->specHannImag[c][0] = cm->specHannImag[c][cm->halfLen - 1] = 0;
	}
}
FILE *dbg = 0;
//int ifa = 0;
/* [PATCHED-AuraDSP P-034] CWTFrameInversion 单声道感知优化：跳过未使用的通道 1 (R) */
void CWTFrameInversion(FFTCompander *cm)
{
	//ifa++;
	unsigned int i, j;
	const int nch = cm->isMono ? 1 : 2;
	// Forward transform
	for (i = 0; i < cm->fftLen; ++i)
	{
		const unsigned int k = (i + cm->mInputPos) & cm->minus_fftLen;
		//fwrite(&cm->mInput[0][k], sizeof(float), 1, dbg);
		for (int c = 0; c < nch; ++c)
			cm->fftBuf[c][cm->bitrevfftshift[i]] = cm->mInput[c][k];
	}
	for (int c = 0; c < nch; ++c)
		cm->fft(cm->fftBuf[c], cm->mSineTab);
	int symIdx;
	for (int c = 0; c < nch; ++c)
	{
		for (i = 1; i < cm->halfLen; i++)
		{
			symIdx = cm->fftLen - i;
			cm->real[c][i] = cm->fftBuf[c][i] + cm->fftBuf[c][symIdx];
			cm->imag[c][i] = -(cm->fftBuf[c][i] - cm->fftBuf[c][symIdx]);
		}
		cm->real[c][0] = cm->fftBuf[c][0] * 2.0f;
		cm->imag[c][0] = 0;
	}
	// Hann windowing
	for (int c = 0; c < nch; ++c)
	{
		cm->specHannReal[c][cm->prepad + 0] = (cm->real[c][0] * 2.0f + cm->real[c][1] + cm->real[c][1]) / 8.0f; // DC
		cm->specHannImag[c][cm->prepad + 0] = 0.0; // DC
		for (i = 1; i < cm->halfLen - 1; i++)
		{
			cm->specHannReal[c][cm->prepad + i] = (cm->real[c][i] * 2.0f + cm->real[c][i - 1] + cm->real[c][i + 1]) / 8.0f;
			cm->specHannImag[c][cm->prepad + i] = (cm->imag[c][i] * 2.0f + cm->imag[c][i - 1] + cm->imag[c][i + 1]) / 8.0f;
		}
		cm->specHannReal[c][cm->prepad + cm->halfLen - 1] = (cm->real[c][cm->halfLen - 1] * 2.0f + cm->real[c][cm->halfLen - 2] + cm->real[c][cm->halfLen - 2]) / 8.0f; // Nyquist
		cm->specHannImag[c][cm->prepad + cm->halfLen - 1] = 0.0f;
	}
	conjugatePadFilteringDepad(cm);
	// Spectral analysis
	float leftMag, rightMag, mask;
	//idxFrame++;
	unsigned int specLen = *((unsigned int *)(cm->octaveSmooth));
	float reciprocal = *((float *)(cm->octaveSmooth + sizeof(unsigned int)));
	unsigned int lpLen = *((unsigned int *)(cm->octaveSmooth + sizeof(unsigned int) + sizeof(float)));
	float *lv1 = (float *)(cm->octaveSmooth + sizeof(unsigned int) + sizeof(float) + sizeof(unsigned int) + (lpLen << 1) * sizeof(unsigned int) + lpLen * sizeof(float));
	float *lv2 = (float *)(cm->octaveSmooth + sizeof(unsigned int) + sizeof(float) + sizeof(unsigned int) + (lpLen << 1) * sizeof(unsigned int) + lpLen * sizeof(float) + (lpLen + 3) * sizeof(float));
	if (!cm->noGridDownsampling)
	{
		for (i = 0; i < cm->procUpTo; i++)
		{
			float lR = cm->specHannReal[0][i];
			float lI = cm->specHannImag[0][i];
			float absV1 = fabsf(lR);
			float absV2 = fabsf(lI);
			leftMag = max((127.0f / 128.0f) * max(absV1, absV2) + (3.0f / 16.0f) * min(absV1, absV2), (27.0f / 32.0f) * max(absV1, absV2) + (71.0f / 128.0f) * min(absV1, absV2));
			if (nch > 1)
			{
				float rR = cm->specHannReal[1][i];
				float rI = cm->specHannImag[1][i];
				absV1 = fabsf(rR);
				absV2 = fabsf(rI);
				rightMag = max((127.0f / 128.0f) * max(absV1, absV2) + (3.0f / 16.0f) * min(absV1, absV2), (27.0f / 32.0f) * max(absV1, absV2) + (71.0f / 128.0f) * min(absV1, absV2));
				cm->mag[i] = (leftMag + rightMag) * 0.5f;
			}
			else
			{
				cm->mag[i] = leftMag;
			}
		}
		ShrinkGridSpectralInterpolator(cm->octaveSmooth, cm->procUpTo, cm->mag, cm->aheight);
		for (i = 0; i < cm->smallGridSize; i++)
		{
			float magNormalized = mag2db(cm->aheight[i]);
				cm->oldBuf[i] = comp_env_step_for(cm, i, cm->oldBuf[i], magNormalized);
			// Log conversion
			float mask = processfftComp(cm, i, comp_detector_db(cm, i, cm->oldBuf[i]));
			cm->finalGain[i] = mask;
		}
		for (i = 0; i < cm->procUpTo; i++)
		{
			float val = i * reciprocal;
			if (val <= lv1[0])
				mask = cm->finalGain[0];
			else if (val >= lv1[lpLen + 3 - 1])
				mask = cm->finalGain[lpLen + 3 - 1];
			else
			{
				size_t j = fast_upper_bound4(lv1, lpLen + 3, &val);
				mask = ((val - lv1[j - 1]) * lv2[j - 1]) * (cm->finalGain[j] - cm->finalGain[j - 1]) + cm->finalGain[j - 1];
			}
			for (int c = 0; c < nch; ++c)
			{
				cm->specHannReal[c][i] = cm->specHannReal[c][i] * mask;
				cm->specHannImag[c][i] = cm->specHannImag[c][i] * mask;
			}
		}
	}
	else
	{
		for (i = 0; i < cm->procUpTo; i++)
		{
			float lR = cm->specHannReal[0][i];
			float lI = cm->specHannImag[0][i];
			float absV1 = fabsf(lR);
			float absV2 = fabsf(lI);
			leftMag = max((127.0f / 128.0f) * max(absV1, absV2) + (3.0f / 16.0f) * min(absV1, absV2), (27.0f / 32.0f) * max(absV1, absV2) + (71.0f / 128.0f) * min(absV1, absV2));
			float magNormalized;
			if (nch > 1)
			{
				float rR = cm->specHannReal[1][i];
				float rI = cm->specHannImag[1][i];
				absV1 = fabsf(rR);
				absV2 = fabsf(rI);
				rightMag = max((127.0f / 128.0f) * max(absV1, absV2) + (3.0f / 16.0f) * min(absV1, absV2), (27.0f / 32.0f) * max(absV1, absV2) + (71.0f / 128.0f) * min(absV1, absV2));
				magNormalized = mag2db((leftMag + rightMag) * 0.5f);
			}
			else
			{
				magNormalized = mag2db(leftMag);
			}
				cm->oldBuf[i] = comp_env_step_for(cm, i, cm->oldBuf[i], magNormalized);
			// Log conversion
			mask = processfftComp(cm, i, comp_detector_db(cm, i, cm->oldBuf[i]));
			for (int c = 0; c < nch; ++c)
			{
				cm->specHannReal[c][i] = cm->specHannReal[c][i] * mask;
				cm->specHannImag[c][i] = cm->specHannImag[c][i] * mask;
			}
		}
	}
	for (int c = 0; c < nch; ++c)
		cm->imag[c][0] = 0;

	// Inverse transform
	for (int c = 0; c < nch; ++c)
	{
		cm->real[c][0] = (cm->specHannReal[c][0] * 2.0f + cm->specHannReal[c][1] + cm->specHannReal[c][1]) / 4.0f; // DC
		cm->imag[c][0] = 0.0; // DC
		for (i = 1; i < cm->halfLen - 1; i++)
		{
			cm->real[c][i] = (cm->specHannReal[c][i] * 2.0f + cm->specHannReal[c][i - 1] + cm->specHannReal[c][i + 1]) / 4.0f;
			cm->imag[c][i] = (cm->specHannImag[c][i] * 2.0f + cm->specHannImag[c][i - 1] + cm->specHannImag[c][i + 1]) / 4.0f;
		}
		cm->real[c][cm->halfLen - 1] = (cm->specHannReal[c][cm->halfLen - 1] * 2.0f + cm->specHannReal[c][cm->halfLen - 2] + cm->specHannReal[c][cm->halfLen - 2]) / 4.0f; // Nyquist
		cm->imag[c][cm->halfLen - 1] = 0.0;
		cm->fftBuf[c][0] = cm->real[c][0];
		for (i = 1; i < cm->halfLen; i++)
		{
			symIdx = cm->fftLen - i;
			unsigned int bitRevFwd = cm->mBitRev[i];
			unsigned int bitRevSym = cm->mBitRev[symIdx];
			cm->fftBuf[c][bitRevFwd] = cm->real[c][i] + (-cm->imag[c][i]);
			cm->fftBuf[c][bitRevSym] = cm->real[c][i] - (-cm->imag[c][i]);
		}
		cm->fft(cm->fftBuf[c], cm->mSineTab);
		for (i = 0; i < cm->fftLen; ++i)
		{
			cm->getbackCorrectedToSpectrum1[c][cm->mBitRev[i]] = cm->fftBuf[c][i] * prec_correctionWnd[i];
		}
		cm->fft(cm->getbackCorrectedToSpectrum1[c], cm->mSineTab);
		float getbackCorrectedToSpectrum1Re = cm->getbackCorrectedToSpectrum1[c][0] / cm->fftLen;
		cm->specHannReal[c][cm->prepad + 0] = cm->real[c][0] * prec_wndCorrectionWeightingLF[0] + getbackCorrectedToSpectrum1Re * prec_wndCorrectionWeightingHF[0];
		cm->specHannImag[c][cm->prepad + 0] = 0;
		for (i = 1; i < cm->halfLen; i++)
		{
			symIdx = cm->fftLen - i;
			getbackCorrectedToSpectrum1Re = (cm->getbackCorrectedToSpectrum1[c][i] + cm->getbackCorrectedToSpectrum1[c][symIdx]) * cm->scalarGain;
			float getbackCorrectedToSpectrum1Im = (-(cm->getbackCorrectedToSpectrum1[c][i] - cm->getbackCorrectedToSpectrum1[c][symIdx])) * cm->scalarGain;
			cm->specHannReal[c][cm->prepad + i] = cm->real[c][i] * prec_wndCorrectionWeightingLF[i] + getbackCorrectedToSpectrum1Re * prec_wndCorrectionWeightingHF[i];
			cm->specHannImag[c][cm->prepad + i] = cm->imag[c][i] * prec_wndCorrectionWeightingLF[i] + getbackCorrectedToSpectrum1Im * prec_wndCorrectionWeightingHF[i];
		}
		// Conjugate pad
		for (i = 0; i < cm->prepad; ++i)
		{
			cm->specHannReal[c][cm->prepad - i - 1] = cm->specHannReal[c][cm->prepad + i + 1];
			cm->specHannImag[c][cm->prepad - i - 1] = -cm->specHannImag[c][cm->prepad + i + 1];
		}
		for (i = 0; i < cm->pospad - 1; ++i)
		{
			cm->specHannReal[c][cm->prepad + cm->halfLen + cm->pospad - i - 2] = cm->specHannReal[c][cm->prepad + cm->halfLen - cm->pospad + i];
			cm->specHannImag[c][cm->prepad + cm->halfLen + cm->pospad - i - 2] = -cm->specHannImag[c][cm->prepad + cm->halfLen - cm->pospad + i];
		}
	}
	unsigned int ptrAcc = 0;
	for (i = 0; i < cm->halfLen; i++)
	{
		unsigned int numMultiplications = prec_mtxStrides[i];
		float sumRe[2] = { 0 };
		float sumIm[2] = { 0 };
		for (j = 0; j < numMultiplications; j++)
		{
			unsigned int readIdx = ptrAcc + j;
			for (int c = 0; c < nch; ++c)
			{
				sumRe[c] += cm->specHannReal[c][prec_mtxElementPos[readIdx]] * (float)prec_correctionMatrix[readIdx];
				sumIm[c] += cm->specHannImag[c][prec_mtxElementPos[readIdx]] * (float)prec_correctionMatrix[readIdx];
			}
		}
		for (int c = 0; c < nch; ++c)
		{
			cm->real[c][i] = sumRe[c];
			cm->imag[c][i] = sumIm[c];
		}
		ptrAcc += numMultiplications;
	}
	for (int c = 0; c < nch; ++c)
	{
		cm->fftBuf[c][0] = cm->real[c][0] / cm->fftLen;
		for (i = 1; i < cm->halfLen; i++)
		{
			symIdx = cm->fftLen - i;
			unsigned int bitRevFwd = cm->mBitRev[i];
			unsigned int bitRevSym = cm->mBitRev[symIdx];
			cm->fftBuf[c][bitRevFwd] = (cm->real[c][i] + (-cm->imag[c][i])) / cm->fftLen;
			cm->fftBuf[c][bitRevSym] = (cm->real[c][i] - (-cm->imag[c][i])) / cm->fftLen;
		}
		cm->fft(cm->fftBuf[c], cm->mSineTab);
	}
	cm->mOutputBufferCount++;
	float *outBuffer = cm->mOutputBuffer[cm->mOutputBufferCount - 1];
	unsigned int currentBlockIndex, nextBlockIndex, blockOffset;
	for (i = 0; i < cm->ovpLen; ++i)
	{
		for (int c = 0; c < nch; ++c)
			outBuffer[c] = cm->mOverlapStage2dash[c][0][i] + cm->fftBuf[c][i];
		if (nch == 1)
			outBuffer[1] = 0.0f;
		outBuffer += 2;
		// overlapping
		currentBlockIndex = 0;
		nextBlockIndex = 1;
		blockOffset = cm->ovpLen;
		while (nextBlockIndex < cm->ovpCount - 1) {
			for (int c = 0; c < nch; ++c)
				cm->mOverlapStage2dash[c][currentBlockIndex][i] = cm->mOverlapStage2dash[c][nextBlockIndex][i] + cm->fftBuf[c][blockOffset + i];
			currentBlockIndex++;
			nextBlockIndex++;
			blockOffset += cm->ovpLen;
		}
		for (int c = 0; c < nch; ++c)
			cm->mOverlapStage2dash[c][currentBlockIndex][i] = cm->fftBuf[c][blockOffset + i];
	}
	cm->mInputSamplesNeeded = cm->ovpLen;
}
/* [PATCHED-AuraDSP P-034] CWTFrameSTFTInversion 单声道感知优化：跳过未使用的通道 1 (R) */
void CWTFrameSTFTInversion(FFTCompander *cm)
{
	//ifa++;
	unsigned int i, j;
	const int nch = cm->isMono ? 1 : 2;
	// Forward transform
	for (i = 0; i < cm->fftLen; ++i)
	{
		const unsigned int k = (i + cm->mInputPos) & cm->minus_fftLen;
		for (int c = 0; c < nch; ++c)
			cm->fftBuf[c][cm->bitrevfftshift[i]] = cm->mInput[c][k] * cm->analysisWnd[i];
	}
	for (int c = 0; c < nch; ++c)
		cm->fft(cm->fftBuf[c], cm->mSineTab);
	int symIdx;
	for (int c = 0; c < nch; ++c)
	{
		for (i = 1; i < cm->halfLen; i++)
		{
			symIdx = cm->fftLen - i;
			cm->real[c][i] = cm->fftBuf[c][i] + cm->fftBuf[c][symIdx];
			cm->imag[c][i] = -(cm->fftBuf[c][i] - cm->fftBuf[c][symIdx]);
		}
		cm->real[c][0] = cm->fftBuf[c][0] * 2.0f;
		cm->imag[c][0] = 0;
	}
	// Hann windowing
	for (int c = 0; c < nch; ++c)
	{
		memcpy(cm->specHannReal[c] + cm->prepad, cm->real[c], cm->halfLen * sizeof(float));
		memcpy(cm->specHannImag[c] + cm->prepad, cm->imag[c], cm->halfLen * sizeof(float));
	}
	conjugatePadFilteringDepad(cm);

	// Spectral analysis
	float leftMag, rightMag, mask;
	unsigned int bitRevFwd, bitRevSym;
	//idxFrame++;
	unsigned int specLen = *((unsigned int *)(cm->octaveSmooth));
	float reciprocal = *((float *)(cm->octaveSmooth + sizeof(unsigned int)));
	unsigned int lpLen = *((unsigned int *)(cm->octaveSmooth + sizeof(unsigned int) + sizeof(float)));
	float *lv1 = (float *)(cm->octaveSmooth + sizeof(unsigned int) + sizeof(float) + sizeof(unsigned int) + (lpLen << 1) * sizeof(unsigned int) + lpLen * sizeof(float));
	float *lv2 = (float *)(cm->octaveSmooth + sizeof(unsigned int) + sizeof(float) + sizeof(unsigned int) + (lpLen << 1) * sizeof(unsigned int) + lpLen * sizeof(float) + (lpLen + 3) * sizeof(float));
	if (!cm->noGridDownsampling)
	{
		for (i = 0; i < cm->procUpTo; i++)
		{
			float lR = cm->specHannReal[0][i];
			float lI = cm->specHannImag[0][i];
			float absV1 = fabsf(lR);
			float absV2 = fabsf(lI);
			leftMag = max((127.0f / 128.0f) * max(absV1, absV2) + (3.0f / 16.0f) * min(absV1, absV2), (27.0f / 32.0f) * max(absV1, absV2) + (71.0f / 128.0f) * min(absV1, absV2));
			if (nch > 1)
			{
				float rR = cm->specHannReal[1][i];
				float rI = cm->specHannImag[1][i];
				absV1 = fabsf(rR);
				absV2 = fabsf(rI);
				rightMag = max((127.0f / 128.0f) * max(absV1, absV2) + (3.0f / 16.0f) * min(absV1, absV2), (27.0f / 32.0f) * max(absV1, absV2) + (71.0f / 128.0f) * min(absV1, absV2));
				cm->mag[i] = (leftMag + rightMag) * 0.5f;
			}
			else
			{
				cm->mag[i] = leftMag;
			}
		}
		ShrinkGridSpectralInterpolator(cm->octaveSmooth, cm->procUpTo, cm->mag, cm->aheight);
		for (i = 0; i < cm->smallGridSize; i++)
		{
			float magNormalized = mag2db(cm->aheight[i]);
				cm->oldBuf[i] = comp_env_step_for(cm, i, cm->oldBuf[i], magNormalized);
			// Log conversion
			float mask = processfftComp(cm, i, comp_detector_db(cm, i, cm->oldBuf[i]));
			cm->finalGain[i] = mask;
		}
		for (i = 0; i < cm->procUpTo; i++)
		{
			float val = i * reciprocal;
			if (val <= lv1[0])
				mask = cm->finalGain[0];
			else if (val >= lv1[lpLen + 3 - 1])
				mask = cm->finalGain[lpLen + 3 - 1];
			else
			{
				size_t j = fast_upper_bound4(lv1, lpLen + 3, &val);
				mask = ((val - lv1[j - 1]) * lv2[j - 1]) * (cm->finalGain[j] - cm->finalGain[j - 1]) + cm->finalGain[j - 1];
			}
			for (int c = 0; c < nch; ++c)
			{
				cm->real[c][i] = cm->real[c][i] * mask;
				cm->imag[c][i] = cm->imag[c][i] * mask;
			}
		}
	}
	else
	{
		for (i = 0; i < cm->procUpTo; i++)
		{
			float lR = cm->specHannReal[0][i];
			float lI = cm->specHannImag[0][i];
			float absV1 = fabsf(lR);
			float absV2 = fabsf(lI);
			leftMag = max((127.0f / 128.0f) * max(absV1, absV2) + (3.0f / 16.0f) * min(absV1, absV2), (27.0f / 32.0f) * max(absV1, absV2) + (71.0f / 128.0f) * min(absV1, absV2));
			float magNormalized;
			if (nch > 1)
			{
				float rR = cm->specHannReal[1][i];
				float rI = cm->specHannImag[1][i];
				absV1 = fabsf(rR);
				absV2 = fabsf(rI);
				rightMag = max((127.0f / 128.0f) * max(absV1, absV2) + (3.0f / 16.0f) * min(absV1, absV2), (27.0f / 32.0f) * max(absV1, absV2) + (71.0f / 128.0f) * min(absV1, absV2));
				magNormalized = mag2db((leftMag + rightMag) * 0.5f);
			}
			else
			{
				magNormalized = mag2db(leftMag);
			}
				cm->oldBuf[i] = comp_env_step_for(cm, i, cm->oldBuf[i], magNormalized);
			// Log conversion
			mask = processfftComp(cm, i, comp_detector_db(cm, i, cm->oldBuf[i]));
			for (int c = 0; c < nch; ++c)
			{
				cm->real[c][i] = cm->real[c][i] * mask;
				cm->imag[c][i] = cm->imag[c][i] * mask;
			}
		}
	}
	for (int c = 0; c < nch; ++c)
		cm->imag[c][0] = 0;

	for (int c = 0; c < nch; ++c)
	{
		cm->fftBuf[c][0] = cm->real[c][0];
		for (i = 1; i < cm->halfLen; i++)
		{
			symIdx = cm->fftLen - i;
			unsigned int bitRevFwd = cm->mBitRev[i];
			unsigned int bitRevSym = cm->mBitRev[symIdx];
			cm->fftBuf[c][bitRevFwd] = (cm->real[c][i] + (-cm->imag[c][i])) * cm->shiftCentre[i];
			cm->fftBuf[c][bitRevSym] = (cm->real[c][i] - (-cm->imag[c][i])) * cm->shiftCentre[i];
		}
		cm->fft(cm->fftBuf[c], cm->mSineTab);
		for (i = 0; i < cm->ovpLen * 2; i++)
		{
			cm->fftBuf[c][i] = cm->fftBuf[c][i + (cm->fftLen / 2 - cm->ovpLen)] * cm->synthesisWnd[i];
		}
	}
	cm->mOutputBufferCount++;
	float *outBuffer = cm->mOutputBuffer[cm->mOutputBufferCount - 1];
	for (i = 0; i < cm->ovpLen; ++i)
	{
		for (int c = 0; c < nch; ++c)
			outBuffer[c] = cm->mOverlapStage2dash[c][0][i] + cm->fftBuf[c][i];
		if (nch == 1)
			outBuffer[1] = 0.0f;
		outBuffer += 2;
		// overlapping
		for (int c = 0; c < nch; ++c)
			cm->mOverlapStage2dash[c][0][i] = cm->fftBuf[c][cm->ovpLen + i];
	}
	cm->mInputSamplesNeeded = cm->ovpLen;
}
static inline double fnc1(double x)
{
	return ((606.0 * x * x) / 1087.0 - (3009.0 * x) / 5513.0 + 712.0 / 5411.0) / (x * x - (496.0 * x) / 541.0 + 719.0 / 1034.0);
}
double complexMultiplicationConj(double xReal, double xImag, double yReal, double yImag)
{
	return xReal * yReal - xImag * yImag;
}
/* [PATCHED-AuraDSP P-034] regularSTFT 单声道感知优化：跳过未使用的通道 1 (R) */
void regularSTFT(FFTCompander *cm)
{
	unsigned int i;
	const int nch = cm->isMono ? 1 : 2;
	// copy to temporary buffer and FHT
	for (i = 0; i < cm->fftLen; ++i)
	{
		const unsigned int k = (i + cm->mInputPos) & cm->minus_fftLen;
		const float w = cm->analysisWnd[i];
		cm->mTempLBuffer[cm->mBitRev[i]] = (cm->mInput[0][k] * w);
		if (nch > 1)
			cm->mTempRBuffer[cm->mBitRev[i]] = (cm->mInput[1][k] * w);
	}
	cm->fft(cm->mTempLBuffer, cm->mSineTab);
	if (nch > 1)
		cm->fft(cm->mTempRBuffer, cm->mSineTab);
	// Spectral analysis
	int symIdx;
	float lR = cm->mTempLBuffer[0] * 2.0f;
	float rR = 0.0f;
	float leftMag, rightMag, mask;
	cm->timeDomainOut[0][0] = lR;
	if (nch > 1)
	{
		rR = cm->mTempRBuffer[0] * 2.0f;
		cm->timeDomainOut[1][0] = rR;
	}
	unsigned int bitRevFwd, bitRevSym;
	//idxFrame++;
	unsigned int specLen = *((unsigned int *)(cm->octaveSmooth));
	float reciprocal = *((float *)(cm->octaveSmooth + sizeof(unsigned int)));
	unsigned int lpLen = *((unsigned int *)(cm->octaveSmooth + sizeof(unsigned int) + sizeof(float)));
	float *lv1 = (float *)(cm->octaveSmooth + sizeof(unsigned int) + sizeof(float) + sizeof(unsigned int) + (lpLen << 1) * sizeof(unsigned int) + lpLen * sizeof(float));
	float *lv2 = (float *)(cm->octaveSmooth + sizeof(unsigned int) + sizeof(float) + sizeof(unsigned int) + (lpLen << 1) * sizeof(unsigned int) + lpLen * sizeof(float) + (lpLen + 3) * sizeof(float));
	if (!cm->noGridDownsampling)
	{
		leftMag = fabsf(lR);
		if (nch > 1)
		{
			rightMag = fabsf(rR);
			cm->mag[0] = (leftMag + rightMag) * 0.5f;
		}
		else
		{
			cm->mag[0] = leftMag;
		}
		for (i = 1; i < cm->procUpTo; i++)
		{
			symIdx = cm->fftLen - i;
			bitRevFwd = cm->mBitRev[i];
			bitRevSym = cm->mBitRev[symIdx];
			lR = cm->mTempLBuffer[i] + cm->mTempLBuffer[symIdx];
			float lI = cm->mTempLBuffer[i] - cm->mTempLBuffer[symIdx];
			float absV1 = fabsf(lR);
			float absV2 = fabsf(lI);
			leftMag = max((127.0f / 128.0f) * max(absV1, absV2) + (3.0f / 16.0f) * min(absV1, absV2), (27.0f / 32.0f) * max(absV1, absV2) + (71.0f / 128.0f) * min(absV1, absV2));
			if (nch > 1)
			{
				rR = cm->mTempRBuffer[i] + cm->mTempRBuffer[symIdx];
				float rI = cm->mTempRBuffer[i] - cm->mTempRBuffer[symIdx];
				absV1 = fabsf(rR);
				absV2 = fabsf(rI);
				rightMag = max((127.0f / 128.0f) * max(absV1, absV2) + (3.0f / 16.0f) * min(absV1, absV2), (27.0f / 32.0f) * max(absV1, absV2) + (71.0f / 128.0f) * min(absV1, absV2));
				cm->mag[i] = (leftMag + rightMag) * 0.5f;
			}
			else
			{
				cm->mag[i] = leftMag;
			}
		}
		ShrinkGridSpectralInterpolator(cm->octaveSmooth, cm->procUpTo, cm->mag, cm->aheight);
		for (i = 0; i < cm->smallGridSize; i++)
		{
			float magNormalized = mag2db(cm->aheight[i]);
				cm->oldBuf[i] = comp_env_step_for(cm, i, cm->oldBuf[i], magNormalized);
			// Log conversion
			float mask = processfftComp(cm, i, comp_detector_db(cm, i, cm->oldBuf[i]));
			cm->finalGain[i] = mask;
		}
		for (i = 1; i < cm->procUpTo; i++)
		{
			symIdx = cm->fftLen - i;
			bitRevFwd = cm->mBitRev[i];
			bitRevSym = cm->mBitRev[symIdx];
			float val = i * reciprocal;
			if (val <= lv1[0])
				mask = cm->finalGain[0];
			else if (val >= lv1[lpLen + 3 - 1])
				mask = cm->finalGain[lpLen + 3 - 1];
			else
			{
				size_t j = fast_upper_bound4(lv1, lpLen + 3, &val);
				mask = ((val - lv1[j - 1]) * lv2[j - 1]) * (cm->finalGain[j] - cm->finalGain[j - 1]) + cm->finalGain[j - 1];
			}
			lR = cm->mTempLBuffer[i] + cm->mTempLBuffer[symIdx];
			float lI = cm->mTempLBuffer[i] - cm->mTempLBuffer[symIdx];
			cm->timeDomainOut[0][bitRevFwd] = (lR + lI) * mask;
			cm->timeDomainOut[0][bitRevSym] = (lR - lI) * mask;
			if (nch > 1)
			{
				rR = cm->mTempRBuffer[i] + cm->mTempRBuffer[symIdx];
				float rI = cm->mTempRBuffer[i] - cm->mTempRBuffer[symIdx];
				cm->timeDomainOut[1][bitRevFwd] = (rR + rI) * mask;
				cm->timeDomainOut[1][bitRevSym] = (rR - rI) * mask;
			}
		}
		//printf("\n");
	}
	else
	{
		leftMag = fabsf(cm->mTempLBuffer[0]);
		float magNormalized;
		if (nch > 1)
		{
			rightMag = fabsf(cm->mTempRBuffer[0]);
			magNormalized = mag2db((leftMag + rightMag) * 0.5f);
		}
		else
		{
			magNormalized = mag2db(leftMag);
		}
				cm->oldBuf[0] = comp_env_step_for(cm, 0, cm->oldBuf[0], magNormalized);
		// Log conversion
		float mask = processfftComp(cm, 0, comp_detector_db(cm, 0, cm->oldBuf[0]));
		cm->timeDomainOut[0][0] = cm->mTempLBuffer[0] * mask;
		if (nch > 1)
			cm->timeDomainOut[1][0] = cm->mTempRBuffer[0] * mask;
		for (i = 1; i < cm->procUpTo; i++)
		{
			symIdx = cm->fftLen - i;
			bitRevFwd = cm->mBitRev[i];
			bitRevSym = cm->mBitRev[symIdx];
			lR = cm->mTempLBuffer[i] + cm->mTempLBuffer[symIdx];
			float lI = cm->mTempLBuffer[i] - cm->mTempLBuffer[symIdx];
			float absV1 = fabsf(lR);
			float absV2 = fabsf(lI);
			leftMag = max((127.0f / 128.0f) * max(absV1, absV2) + (3.0f / 16.0f) * min(absV1, absV2), (27.0f / 32.0f) * max(absV1, absV2) + (71.0f / 128.0f) * min(absV1, absV2));
			if (nch > 1)
			{
				rR = cm->mTempRBuffer[i] + cm->mTempRBuffer[symIdx];
				float rI = cm->mTempRBuffer[i] - cm->mTempRBuffer[symIdx];
				absV1 = fabsf(rR);
				absV2 = fabsf(rI);
				rightMag = max((127.0f / 128.0f) * max(absV1, absV2) + (3.0f / 16.0f) * min(absV1, absV2), (27.0f / 32.0f) * max(absV1, absV2) + (71.0f / 128.0f) * min(absV1, absV2));
				magNormalized = mag2db((leftMag + rightMag) * 0.5f);
			}
			else
			{
				magNormalized = mag2db(leftMag);
			}
				cm->oldBuf[i] = comp_env_step_for(cm, i, cm->oldBuf[i], magNormalized);
			// Log conversion
			mask = processfftComp(cm, i, comp_detector_db(cm, i, cm->oldBuf[i]));
			cm->timeDomainOut[0][bitRevFwd] = (lR + lI) * mask;
			cm->timeDomainOut[0][bitRevSym] = (lR - lI) * mask;
			if (nch > 1)
			{
				rR = cm->mTempRBuffer[i] + cm->mTempRBuffer[symIdx];
				float rI = cm->mTempRBuffer[i] - cm->mTempRBuffer[symIdx];
				cm->timeDomainOut[1][bitRevFwd] = (rR + rI) * mask;
				cm->timeDomainOut[1][bitRevSym] = (rR - rI) * mask;
			}
		}
	}
	for (i = cm->procUpTo; i < cm->halfLen; i++)
	{
		symIdx = cm->fftLen - i;
		bitRevFwd = cm->mBitRev[i];
		bitRevSym = cm->mBitRev[symIdx];
		lR = cm->mTempLBuffer[i] + cm->mTempLBuffer[symIdx];
		float lI = cm->mTempLBuffer[i] - cm->mTempLBuffer[symIdx];
		cm->timeDomainOut[0][bitRevFwd] = lR + lI;
		cm->timeDomainOut[0][bitRevSym] = lR - lI;
		if (nch > 1)
		{
			rR = cm->mTempRBuffer[i] + cm->mTempRBuffer[symIdx];
			float rI = cm->mTempRBuffer[i] - cm->mTempRBuffer[symIdx];
			cm->timeDomainOut[1][bitRevFwd] = rR + rI;
			cm->timeDomainOut[1][bitRevSym] = rR - rI;
		}
	}
	// reconstitute left/right channels
	for (int c = 0; c < nch; ++c)
	{
		cm->fft(cm->timeDomainOut[c], cm->mSineTab);
		for (i = 0; i < cm->fftLen; i++)
			cm->timeDomainOut[c][i] = cm->timeDomainOut[c][i] * cm->synthesisWnd[i];
	}
	cm->mOutputBufferCount++;
	float *outBuffer = cm->mOutputBuffer[cm->mOutputBufferCount - 1];
	unsigned int currentBlockIndex, nextBlockIndex, blockOffset;
	for (i = 0; i < cm->ovpLen; ++i)
	{
		for (int c = 0; c < nch; ++c)
			outBuffer[c] = cm->mOverlapStage2dash[c][0][i] + cm->timeDomainOut[c][i];
		if (nch == 1)
			outBuffer[1] = 0.0f;
		outBuffer += 2;
		// overlapping
		currentBlockIndex = 0;
		nextBlockIndex = 1;
		blockOffset = cm->ovpLen;
		while (nextBlockIndex < cm->ovpCount - 1) {
			for (int c = 0; c < nch; ++c)
				cm->mOverlapStage2dash[c][currentBlockIndex][i] = cm->mOverlapStage2dash[c][nextBlockIndex][i] + cm->timeDomainOut[c][blockOffset + i];
			currentBlockIndex++;
			nextBlockIndex++;
			blockOffset += cm->ovpLen;
		}
		for (int c = 0; c < nch; ++c)
			cm->mOverlapStage2dash[c][currentBlockIndex][i] = cm->timeDomainOut[c][blockOffset + i];
	}
	cm->mInputSamplesNeeded = cm->ovpLen;
}
/* ---- B1-d：启动缺额与分块处理 -------------------------------------------------
 * 原实现两个缺陷（同一根因：把「本块没产出」当成「本块无需改动」）：
 *   ① 抽干循环在 OutputBufferCount==0 时一次都不执行，于是输出缓冲里仍是
 *      **未处理的输入**（调用方 in==out 原地处理），启动段最多 ovpLen 个样本
 *      原声直通，并与稍后产出的处理流叠加（双声/梳状滤波）。
 *   ② 块长 n 与 hop(ovpLen) 不整除时，「已产出-已交付」需要永久落后一个相位
 *      量，否则在部分调用上必然取不到输出；旧实现靠 ① 的"泄漏"意外维持平衡，
 *      于是泄漏是周期性的、并非只在启动时发生（实测 441 帧块 7 次、500 帧块 2 次）。
 * 修法：显式把相位落后做出来 —— 启动先以静音吐出 D = ovpLen - gcd(ovpLen,chunk)
 * 个样本（OLA 爬升段本来就是静音，吐静音不损失任何信号），此后可用输出恒 >= 0；
 * 抽干仍不足时补静音，绝不把未处理的输入留在输出里。
 * 副作用：块长不整除 hop 时延迟 = (fftLen-ovpLen) + D，D 必须计入上报延迟。 */

static unsigned int comp_gcd_u(unsigned int a, unsigned int b)
{
	while (b) { unsigned int t = a % b; a = b; b = t; }
	return a;
}

unsigned int CompressorStartupDeficit(unsigned int ovpLen, unsigned int blockLen)
{
	if (ovpLen == 0)
		return 0;
	/* 必须用**完整块长**，不能先裁到 ovpLen 再取 gcd：相位只由 blockLen 与
	 * ovpLen 的最大公约数决定。实测教训：441 帧块 @hop256 的真缺额是
	 * 256-gcd(256,441)=255，而先裁到 256 会得到 256-gcd(256,256)=0，
	 * 脉冲位移因此少 247 帧。blockLen==0（尚未处理过任何块）按整 hop 处理。 */
	if (blockLen == 0)
		return 0;
	return ovpLen - comp_gcd_u(ovpLen, blockLen);
}

/* 写 n 个立体声静音（out 与 in 可能是同一块内存，不能 memset 整片）。 */
static void comp_zero_pairs(float *outL, float *outR, unsigned int n)
{
	unsigned int i;
	for (i = 0; i < n; ++i) { *outL++ = 0.0f; *outR++ = 0.0f; }
}

/* 喂 n(<=ovpLen) 个样本：填充 → 启动缺额 → 抽干。恒写满 n 个输出样本。 */
static void comp_process_chunk(FFTCompander *cm, const float *inLeft, const float *inRight,
                               unsigned int inSampleCount, float *outL, float *outR)
{
	unsigned int outSampleCount = 0, copyCount, rem = inSampleCount;

	while (rem > 0)
	{
		copyCount = min(cm->mInputSamplesNeeded, rem);
		{
			float *sampDL = &cm->mInput[0][cm->mInputPos];
			float *sampDR = &cm->mInput[1][cm->mInputPos];
			const float *max = inLeft + copyCount;
			while (inLeft < max)
			{
				*sampDL = *inLeft;
				*sampDR = *inRight;
				inLeft += 1;
				inRight += 1;
				sampDL += 1;
				sampDR += 1;
			}
		}
		rem -= copyCount;
		cm->mInputPos = (cm->mInputPos + copyCount) & cm->minus_fftLen;
		cm->mInputSamplesNeeded -= copyCount;
		if (cm->mInputSamplesNeeded == 0)
			cm->process(cm);
	}
	/* 启动缺额：把 OLA 爬升段的静音先交付掉，再接上真正的处理流 */
	if (cm->mOutputDeficit > 0)
	{
		copyCount = min((unsigned int)cm->mOutputDeficit, inSampleCount);
		comp_zero_pairs(outL, outR, copyCount);
		outL += copyCount;
		outR += copyCount;
		outSampleCount += copyCount;
		cm->mOutputDeficit -= (int)copyCount;
	}
	while ((cm->mOutputBufferCount > 0) && (outSampleCount < inSampleCount)) {
		float *sampD = cm->mOutputBuffer[0];
		copyCount = min(cm->ovpLen - cm->mOutputReadSampleOffset, inSampleCount - outSampleCount);
		float *out = sampD + (cm->mOutputReadSampleOffset * 2);
		float *max = outL + copyCount;
		while (outL < max)
		{
			*outL = *out;
			out += 1;
			*outR = *out;
			out += 1;
			outL += 1;
			outR += 1;
		}
		outSampleCount += copyCount;
		cm->mOutputReadSampleOffset += copyCount;
		if (cm->mOutputReadSampleOffset >= cm->ovpLen)
		{
			cm->mOutputBufferCount--;
			cm->mOutputReadSampleOffset = 0;
			if (cm->mOutputBufferCount > 0) {
				unsigned int i;
				float *moveToEnd = cm->mOutputBuffer[0];
				// Shift the buffers so that the current one for reading is at index 0
				for (i = 1; i < MAX_OUTPUT_BUFFERS_DRS; i++)
					cm->mOutputBuffer[i - 1] = cm->mOutputBuffer[i];
				cm->mOutputBuffer[MAX_OUTPUT_BUFFERS_DRS - 1] = 0;
				// Move the previous first buffer to the end (first null pointer)
				for (i = 0; i < MAX_OUTPUT_BUFFERS_DRS; i++)
				{
					if (!cm->mOutputBuffer[i])
					{
						cm->mOutputBuffer[i] = moveToEnd;
						break;
					}
				}
			}
		}
	}
	/* 仍不够：仅可能出现在启动头几块（管线还没有任何产出）。补静音而不是
	 * 保留输入——保留输入就是原声直通。 */
	if (outSampleCount < inSampleCount)
		comp_zero_pairs(outL, outR, inSampleCount - outSampleCount);
}

int FFTCompanderProcessSamples(FFTCompander *cm, const float *inLeft, const float *inRight, unsigned int inSampleCount, float *outL, float *outR)
{
	unsigned int done = 0;
	if (!cm || !inLeft || !inRight || !outL || !outR || inSampleCount == 0)
		return 0;
	if (cm->mOutputDeficit < 0)
		cm->mOutputDeficit = (int)CompressorStartupDeficit(cm->ovpLen, inSampleCount);
	/* 单次至多推进一个 hop：process() 每次 ++mOutputBufferCount 并按 count-1
	 * 取址，一次攒多个 hop 会把 FIFO 直接冲爆（旧实现的隐藏堆写，只因唯一调用
	 * 方恰好按 ovpLen 分块才没触发）。 */
	while (done < inSampleCount)
	{
		unsigned int c = inSampleCount - done;
		if (c > cm->ovpLen)
			c = cm->ovpLen;
		comp_process_chunk(cm, inLeft + done, inRight + done, c, outL + done, outR + done);
		done += c;
	}
	return done;
}

/* [PATCHED-AuraDSP P-034] 单声道分块处理与样本推进 */
static void comp_zero_mono(float *out, unsigned int n)
{
	unsigned int i;
	for (i = 0; i < n; ++i) { *out++ = 0.0f; }
}

static void comp_process_chunk_mono(FFTCompander *cm, const float *in,
                                    unsigned int inSampleCount, float *out)
{
	unsigned int outSampleCount = 0, copyCount, rem = inSampleCount;

	while (rem > 0)
	{
		copyCount = min(cm->mInputSamplesNeeded, rem);
		{
			float *sampD = &cm->mInput[0][cm->mInputPos];
			const float *max = in + copyCount;
			while (in < max)
			{
				*sampD = *in;
				in += 1;
				sampD += 1;
			}
		}
		rem -= copyCount;
		cm->mInputPos = (cm->mInputPos + copyCount) & cm->minus_fftLen;
		cm->mInputSamplesNeeded -= copyCount;
		if (cm->mInputSamplesNeeded == 0)
			cm->process(cm);
	}
	/* 启动缺额：把 OLA 爬升段的静音先交付掉，再接上真正的处理流 */
	if (cm->mOutputDeficit > 0)
	{
		copyCount = min((unsigned int)cm->mOutputDeficit, inSampleCount);
		comp_zero_mono(out, copyCount);
		out += copyCount;
		outSampleCount += copyCount;
		cm->mOutputDeficit -= (int)copyCount;
	}
	while ((cm->mOutputBufferCount > 0) && (outSampleCount < inSampleCount)) {
		float *sampD = cm->mOutputBuffer[0];
		copyCount = min(cm->ovpLen - cm->mOutputReadSampleOffset, inSampleCount - outSampleCount);
		float *src = sampD + (cm->mOutputReadSampleOffset * 2);
		float *max = out + copyCount;
		while (out < max)
		{
			*out = *src;
			src += 2;
			out += 1;
		}
		outSampleCount += copyCount;
		cm->mOutputReadSampleOffset += copyCount;
		if (cm->mOutputReadSampleOffset >= cm->ovpLen)
		{
			cm->mOutputBufferCount--;
			cm->mOutputReadSampleOffset = 0;
			if (cm->mOutputBufferCount > 0) {
				unsigned int i;
				float *moveToEnd = cm->mOutputBuffer[0];
				for (i = 1; i < MAX_OUTPUT_BUFFERS_DRS; i++)
					cm->mOutputBuffer[i - 1] = cm->mOutputBuffer[i];
				cm->mOutputBuffer[MAX_OUTPUT_BUFFERS_DRS - 1] = 0;
				for (i = 0; i < MAX_OUTPUT_BUFFERS_DRS; i++)
				{
					if (!cm->mOutputBuffer[i])
					{
						cm->mOutputBuffer[i] = moveToEnd;
						break;
					}
				}
			}
		}
	}
	if (outSampleCount < inSampleCount)
		comp_zero_mono(out, inSampleCount - outSampleCount);
}

int FFTCompanderProcessSamplesMono(FFTCompander *cm, const float *in, unsigned int inSampleCount, float *out)
{
	unsigned int done = 0;
	if (!cm || !in || !out || inSampleCount == 0)
		return 0;
	if (cm->mOutputDeficit < 0)
		cm->mOutputDeficit = (int)CompressorStartupDeficit(cm->ovpLen, inSampleCount);
	while (done < inSampleCount)
	{
		unsigned int c = inSampleCount - done;
		if (c > cm->ovpLen)
			c = cm->ovpLen;
		comp_process_chunk_mono(cm, in + done, c, out + done);
		done += c;
	}
	return done;
}
void FFTCompanderSetavgBW(FFTCompander *cm, double avgBW)
{
	unsigned int fcLen;
	size_t virtualStructSize = EstimateMemorySpectralInterpolator(&fcLen, cm->procUpTo, avgBW, &cm->smallGridSize);
	if (fcLen)
	{
		cm->noGridDownsampling = 0;
		InitSpectralInterpolator(cm->octaveSmooth, fcLen, cm->procUpTo, avgBW);
	}
	else
	{
		cm->smallGridSize = 0;
		cm->noGridDownsampling = 1;
	}
}
static inline void filter2(float *Zre, float *Zim, float *bRe, float *aRe, float *aIm, float Xi, float *yRe, float *yIm)
{
	*yRe = *bRe * Xi + *Zre;
	*yIm = *Zim;
	*Zre = -*aRe * *yRe - -*aIm * *yIm;
	*Zim = -*aRe * *yIm + -*aIm * *yRe;
}
void HSHOSVF2nd(double gain, double overallGainDb, float *c1, float *c2, float *d0, float *d1, float *overallGain, double *trigo)
{
	double GB = pow(10.0, ((1.0 / sqrt(2.0)) * gain / 20.0));
	double G = pow(10.0, gain / 20.0);
	*overallGain = (float)pow(10.0, overallGainDb / 20.0);
	double gR;
	if (fabs(gain) < 8.0 * DBL_EPSILON)
		gR = 0;
	else
		gR = (G * G - GB * GB) / (GB * GB - 1);
	double ratOrd = sqrt(gR);
	double ratRO = sqrt(sqrt(gR));
	double gP1 = sqrt(G);
	const double si = 0.70710678118654752440084436210485;
	*c1 = (float)(2.0 - 2.0 * (trigo[1] - ratOrd) / (trigo[1] + ratOrd - 2.0 * ratRO * trigo[0] * si));
	*c2 = (float)((ratRO * trigo[3]) / (ratRO * trigo[3] - si * trigo[2]));
	*d0 = (float)((ratOrd + G * trigo[1] - 2.0 * gP1 * ratRO * trigo[0] * si) / (trigo[1] + ratOrd - 2.0 * ratRO * trigo[0] * si));
	*d1 = (float)((ratRO * trigo[3] - gP1 * si * trigo[2]) / (ratRO * trigo[3] - si * trigo[2]));
}
void HSHOSVF2ndNoOverallGain(double gain, float *c1, float *c2, float *d0, float *d1, double *trigo)
{
	double GB = pow(10.0, ((1.0 / sqrt(2.0)) * gain / 20.0));
	double G = pow(10.0, gain / 20.0);
	double gR;
	if (fabs(gain) < 8.0 * DBL_EPSILON)
		gR = 0;
	else
		gR = (G * G - GB * GB) / (GB * GB - 1);
	double ratOrd = sqrt(gR);
	double ratRO = sqrt(sqrt(gR));
	double gP1 = sqrt(G);
	const double si = 0.70710678118654752440084436210485;
	*c1 = (float)(2.0 - 2.0 * (trigo[1] - ratOrd) / (trigo[1] + ratOrd - 2.0 * ratRO * trigo[0] * si));
	*c2 = (float)((ratRO * trigo[3]) / (ratRO * trigo[3] - si * trigo[2]));
	*d0 = (float)((ratOrd + G * trigo[1] - 2.0 * gP1 * ratRO * trigo[0] * si) / (trigo[1] + ratOrd - 2.0 * ratRO * trigo[0] * si));
	*d1 = (float)((ratRO * trigo[3] - gP1 * si * trigo[2]) / (ratRO * trigo[3] - si * trigo[2]));
}
void HSHOSVF2ndPrecompute(double fs, double fc, double *trigo)
{
	double Dw = M_PI * (fc / fs - 0.5);
	double ntD = tan(Dw);
	double ntD2 = ntD * ntD;
	double stD = sin(Dw);
	double ctD = cos(Dw);
	trigo[0] = ntD;
	trigo[1] = ntD2;
	trigo[2] = stD;
	trigo[3] = ctD;
}
void LLraisedCosTblFloat(float *dst, int n, int overlapCount)
{
	const double twopi_over_n = 6.283185307179586476925286766559 / n;
	const double scalefac = 1.0 / n;
	float power = 1.0f;
	if (overlapCount == 2)
		power = 0.5f;
	for (int i = 0; i < n; ++i)
		dst[i] = (float)(scalefac * pow(0.5 * (1.0 - cos(twopi_over_n * (i + 0.5))), power));
}
void LLCreatePostWindowFloat(float *dst, int windowSize, int overlapCount)
{
	const float powerIntegrals[8] = { 1.0f, 1.0f / 2.0f, 3.0f / 8.0f, 5.0f / 16.0f, 35.0f / 128.0f,
		63.0f / 256.0f, 231.0f / 1024.0f, 429.0f / 2048.0f };
	int power = 1;
	if (overlapCount == 2)
		power = 0;
	const float scalefac = (float)windowSize * (powerIntegrals[1] / powerIntegrals[power + 1]);
	LLraisedCosTblFloat(dst, windowSize, overlapCount);
	for (int i = 0; i < windowSize; ++i)
		dst[i] *= scalefac;
}
/* [PATCHED-AuraDSP P-115] CompInit OOM 清理：FFTCompanderInit 的临时堆块统一登记；任一步失败时
 * 释放此前已分配块，成功路径仍由原 free 点释放。 */
typedef struct { void *p[32]; int n; } CompAllocArena;
static void *comp_arena_malloc(CompAllocArena *a, size_t size)
{
	void *p = malloc(size);
	if (!p) return NULL;
	if (a->n >= (int)(sizeof(a->p) / sizeof(a->p[0]))) { free(p); return NULL; }
	a->p[a->n++] = p;
	return p;
}
static void comp_arena_free_all(CompAllocArena *a)
{
	for (int i = 0; i < a->n; ++i) free(a->p[i]);
	a->n = 0;
}
static void comp_arena_forget(CompAllocArena *a, void *p)
{
	for (int i = 0; i < a->n; ++i)
		if (a->p[i] == p) { a->p[i] = a->p[--a->n]; return; }
}
int FFTCompanderInit(FFTCompander *cm, float fs, int tfresolution, unsigned int reqSynthesisWnd, double HFSamplingLimit)
{
	unsigned int i, j, k;
	CompAllocArena arena = {0};
	double oct;
	// FFT method
	if (tfresolution == 0) // STFT
	{
		cm->fftLen = 2048;
		cm->ovpCount = 8;
		cm->process = regularSTFT;
	}
	else if (tfresolution == 1) // CWT
	{
		cm->fftLen = 4096;
		cm->ovpCount = 8;
		oct = 32;
		cm->process = CWTFrameInversion;
	}
	else if (tfresolution == 2) // CWT STFT inverse
	{
		cm->fftLen = 4096;
		cm->ovpCount = 8;
		oct = 32;
		cm->process = CWTFrameSTFTInversion;
	}
	else
	{
		cm->fftLen = 32;
		cm->ovpCount = 1;
	}
	if (cm->fftLen == 32)
		cm->fft = DFT32;
	else if (cm->fftLen == 64)
		cm->fft = DFT64;
	else if (cm->fftLen == 128)
		cm->fft = DFT128;
	else if (cm->fftLen == 256)
		cm->fft = DFT256;
	else if (cm->fftLen == 512)
		cm->fft = DFT512;
	else if (cm->fftLen == 1024)
		cm->fft = DFT1024;
	else if (cm->fftLen == 2048)
		cm->fft = DFT2048;
	else if (cm->fftLen == 4096)
		cm->fft = DFT4096;
	else
		cm->fft = DFT8192;
	cm->minus_fftLen = cm->fftLen - 1;
	cm->ovpLen = cm->fftLen / cm->ovpCount;
	cm->halfLen = (cm->fftLen >> 1) + 1;
	cm->smpShift = (cm->fftLen - (cm->ovpLen << 1));
	const float desiredProcessFreq = 24000.0f;
	unsigned int idx = (unsigned int)(desiredProcessFreq / (fs / (float)cm->fftLen)) + 1UL;
	if (idx > cm->halfLen)
		cm->procUpTo = cm->halfLen;
	else
		cm->procUpTo = idx;
	LLbitReversalTbl(cm->mBitRev, cm->fftLen);
	fhtsinHalfTblFloat(cm->mSineTab, cm->fftLen);
	for (i = 0; i < MAX_OUTPUT_BUFFERS_DRS; i++)
		cm->mOutputBuffer[i] = cm->buffer[i];
	cm->mInputSamplesNeeded = cm->ovpLen;
	cm->mInputPos = 0;
	cm->mOutputBufferCount = 0;
	cm->mOutputReadSampleOffset = 0;
	/* B1-d：启动缺额待首次调用按实际块长确定（Init 时块长未必已知）。 */
	cm->mOutputDeficit = -1;
	/* B1-d：OLA 反馈态与输入环必须清零。原来只有 mInputPos/计数被重置，缓冲区
	 * 仍是上一次 Init（影子槽被复用）留下的**上一份音频**——那段残留会被
	 * 当成输入参与 FFT，并从爬升段直接漏进输出。首次使用恰好落在 calloc 的
	 * 零内存上，所以这个缺陷只在改参数（重新 Init）后出现。 */
	memset(cm->mInput[0], 0, sizeof(cm->mInput[0]));
	memset(cm->mInput[1], 0, sizeof(cm->mInput[1]));
	memset(cm->mOverlapStage2dash[0], 0, sizeof(cm->mOverlapStage2dash[0]));
	memset(cm->mOverlapStage2dash[1], 0, sizeof(cm->mOverlapStage2dash[1]));
	LLraisedCosTblFloat(cm->analysisWnd, cm->fftLen, cm->ovpCount);
	LLCreatePostWindowFloat(cm->synthesisWnd, cm->fftLen, cm->ovpCount);
	for (i = 0; i < cm->fftLen; ++i)
		cm->synthesisWnd[i] *= 0.5f * (2.0f / (float)cm->ovpCount);
	FFTCompanderSetavgBW(cm, 1.2);
	cm->spectralRate = fs / (float)cm->fftLen * (float)cm->ovpCount;
	/* [PATCHED-AuraDSP P-069] 低电平启动不得从 -20dB 产生瞬时衰减。 */
	for (i = 0; i < HALFWNDLEN_DRS; i++)
		cm->oldBuf[i] = -100.0f;
	unsigned int NFFTDIV2 = cm->fftLen >> 1;
	for (i = 0; i < cm->halfLen; i++)
	{
		if (i % 2 == 0)
			cm->shiftCentre[i] = 1;
		else
			cm->shiftCentre[i] = -1;
	}
	// Initialization
	for (i = 0; i < cm->halfLen; i++)
		cm->corrF[i] = 1.0;
	// Copy overlapping buffer to FFT buffer with fftshift
	unsigned int *idxfftshift = (unsigned int *)comp_arena_malloc(&arena, cm->fftLen * sizeof(unsigned int));
	if (!idxfftshift) { comp_arena_free_all(&arena); return -1; }
	for (i = 0; i < NFFTDIV2; i++)
		idxfftshift[i] = NFFTDIV2 + i;
	for (i = NFFTDIV2; i < cm->fftLen; i++)
		idxfftshift[i] = i - NFFTDIV2;
	for (i = 0; i < cm->fftLen; i++)
		cm->bitrevfftshift[i] = cm->mBitRev[idxfftshift[i]];
	unsigned int zp = 1;
	// number of points of pre andpost padding used to set initial conditions
	cm->prepad = (unsigned int)(cm->fftLen / 102.4);
	cm->pospad = (unsigned int)(cm->fftLen / 102.4) + 2;
	if (tfresolution > 1 && tfresolution < 3)
	{
		double *thetas1 = (double *)comp_arena_malloc(&arena, (cm->prepad + cm->fftLen + cm->pospad - 1) * sizeof(double));
		if (!thetas1) { comp_arena_free_all(&arena); return -1; }
		for (i = 0; i < cm->halfLen + cm->pospad - 1; i++)
			thetas1[cm->prepad + i] = i;
		thetas1[cm->prepad] = DBL_EPSILON;
		for (i = 0; i < cm->prepad; i++)
			thetas1[cm->prepad - i - 1] = i + 1;
		for (i = 0; i < cm->prepad + cm->halfLen - 1; i++)
			thetas1[cm->prepad + cm->halfLen + i] = thetas1[cm->prepad + cm->halfLen - i - 2];
		double *synWnd = (double *)comp_arena_malloc(&arena, cm->fftLen * sizeof(double));
		if (!synWnd) { comp_arena_free_all(&arena); return -1; }
		genWndDBL(synWnd, cm->fftLen, "hann");
		double *analysisWnd = (double *)comp_arena_malloc(&arena, cm->fftLen * sizeof(double));
		if (!analysisWnd) { comp_arena_free_all(&arena); return -1; }
		double *b = (double *)comp_arena_malloc(&arena, (cm->prepad + cm->halfLen + cm->pospad - 1) * sizeof(double));
		if (!b) { comp_arena_free_all(&arena); return -1; }
		double *c1 = (double *)comp_arena_malloc(&arena, (cm->prepad + cm->halfLen + cm->pospad - 1) * sizeof(double));
		if (!c1) { comp_arena_free_all(&arena); return -1; }
		double *c2 = (double *)comp_arena_malloc(&arena, (cm->prepad + cm->halfLen + cm->pospad - 1) * sizeof(double));
		if (!c2) { comp_arena_free_all(&arena); return -1; }
		for (i = 0; i < cm->fftLen; i++)
		{
			analysisWnd[i] = pow(synWnd[i], 1.0 / reqSynthesisWnd);
			cm->analysisWnd[i] = (float)analysisWnd[i];
		}
		double *chopedWnd1 = analysisWnd + cm->halfLen - 1;
		double *chopedWnd2 = synWnd + cm->halfLen - 1;
		unsigned int div = (unsigned int)round(cm->ovpLen / (1 + HFSamplingLimit));
		unsigned int halfWndLen = cm->halfLen - 1;
		double *digw = (double *)comp_arena_malloc(&arena, halfWndLen * sizeof(double));
		if (!digw) { comp_arena_free_all(&arena); return -1; }
		linspace(digw, 0, M_PI - M_PI / halfWndLen, halfWndLen);
		digw[halfWndLen - 1] = M_PI - M_PI / halfWndLen;
		double sRe = cos(digw[div - 1]);
		double sIm = sin(digw[div - 1]);
		double *hHopPt = (double *)comp_arena_malloc(&arena, (cm->prepad + cm->halfLen + cm->pospad - 1) * sizeof(double));
		if (!hHopPt) { comp_arena_free_all(&arena); return -1; }
		double tmpRe, tmpIm;
		complexMultiplication(sRe, sIm, sRe, sIm, &tmpRe, &tmpIm);
		double wndPwr = pow(chopedWnd2[div - 1], reqSynthesisWnd);
		double top = -DBL_MIN, down = DBL_MAX;
		for (i = 0; i < (cm->prepad + cm->halfLen + cm->pospad - 1); i++)
		{
			double sigmas = (thetas1[i] / cm->fftLen) / oct / M_PI * cm->fftLen;
			double mp = exp(-137 / (100 * sigmas));
			double a1 = 2.0 * cos(fnc1(sigmas) / sigmas) * mp;
			double a[3] = { 1.0, -a1, mp * mp };
			double b = a[0] + a[1] + a[2];
			c1[i] = 2.0 - a1;
			c2[i] = b / c1[i];
			double bDeflatedRe = tmpRe * b;
			double bDeflatedIm = tmpIm * b;
			double aDeflatedRe = tmpRe + sRe * a[1] + a[2];
			double aDeflatedIm = tmpIm + sIm * a[1];
			double hHopPtCplxRe, hHopPtCplxIm;
			//printf("%d %1.14lf %1.14lf %1.14lf %1.14lf\n", i + 1, bDeflatedRe, bDeflatedIm, aDeflatedRe, aDeflatedIm);
			cdivid(bDeflatedRe, bDeflatedIm, aDeflatedRe, aDeflatedIm, &hHopPtCplxRe, &hHopPtCplxIm);
			hHopPt[i] = complexMultiplicationConj(hHopPtCplxRe, hHopPtCplxIm, hHopPtCplxRe, -hHopPtCplxIm) * chopedWnd1[div - 1] * wndPwr;
			if (hHopPt[i] > top)
				top = hHopPt[i];
			if (hHopPt[i] < down)
				down = hHopPt[i];
		}
		double thres = (top + down) / 2.0;
		double *shiftedhHopPt = hHopPt + cm->prepad;
		char isEmpty = 1;
		for (i = 0; i < cm->halfLen; i++)
		{
			if (shiftedhHopPt[i] <= thres)
			{
				isEmpty = 0;
				break;
			}
		}
		unsigned int firstUndersampling = cm->prepad + min(i + 1, (unsigned int)(cm->fftLen / 4 - 1) - cm->prepad) - 1;
		if (!isEmpty)
		{
			double thetaclipping = thetas1[firstUndersampling - 1];
			unsigned int len = cm->halfLen - firstUndersampling + 1;
			for (i = 0; i < len; i++)
				thetas1[i + firstUndersampling - 1] = thetaclipping;
			for (i = 0; i < cm->prepad; i++)
				thetas1[i] = thetas1[cm->prepad * 2 - i];
			len = cm->halfLen - (cm->halfLen - cm->prepad - cm->pospad + 1);
			for (i = 0; i < len; i++)
				thetas1[cm->halfLen + i] = thetas1[cm->halfLen - i - 2];
			// Eliminate oscillation around corner
			double time = 0.026 * cm->fftLen / zp; // More elements in array less smoothing is needed
			double alpha = 1 / (1 + time);
			double alph = tan((M_PI * alpha) / 2.0);
			double bCoef = alph / (1.0 + alph);
			double iir_b[2] = { bCoef, bCoef };
			double iir_a = -(1.0 - alph) / (1.0 + alph);
			double zi = (iir_b[1] - iir_b[0] * iir_a) / (1.0 + iir_a);
			double *ytemp = (double *)comp_arena_malloc(&arena, (cm->prepad + cm->halfLen + cm->pospad - 1 + 2 * 3) * sizeof(double));
			if (!ytemp) { comp_arena_free_all(&arena); return -1; }
			ytemp[0] = 2.0 * thetas1[0] - thetas1[3];
			ytemp[1] = 2.0 * thetas1[0] - thetas1[2];
			ytemp[2] = 2.0 * thetas1[0] - thetas1[1];
			memcpy(ytemp + 3, thetas1, (cm->prepad + cm->halfLen + cm->pospad - 1) * sizeof(double));
			ytemp[3 + (cm->prepad + cm->halfLen + cm->pospad - 1) + 0] = 2.0 * thetas1[cm->prepad + cm->halfLen + cm->pospad - 2] - thetas1[cm->prepad + cm->halfLen + cm->pospad - 3];
			ytemp[3 + (cm->prepad + cm->halfLen + cm->pospad - 1) + 1] = 2.0 * thetas1[cm->prepad + cm->halfLen + cm->pospad - 2] - thetas1[cm->prepad + cm->halfLen + cm->pospad - 4];
			ytemp[3 + (cm->prepad + cm->halfLen + cm->pospad - 1) + 2] = 2.0 * thetas1[cm->prepad + cm->halfLen + cm->pospad - 2] - thetas1[cm->prepad + cm->halfLen + cm->pospad - 5];
			double zLPF = zi * ytemp[0];
			for (i = 0; i < (cm->prepad + cm->halfLen + cm->pospad - 1 + 2 * 3); i++)
			{
				double out = ytemp[i] * bCoef + zLPF;
				zLPF = ytemp[i] * bCoef - iir_a * out;
				ytemp[i] = out;
			}
			int left = 0;
			int right = (cm->prepad + cm->halfLen + cm->pospad - 1 + 2 * 3 - 1);
			while (left < right)
			{
				double tmp = ytemp[left];
				ytemp[left++] = ytemp[right];
				ytemp[right--] = tmp;
			}
			zLPF = zi * ytemp[0];
			for (i = 0; i < (cm->prepad + cm->halfLen + cm->pospad - 1 + 2 * 3); i++)
			{
				double out = ytemp[i] * bCoef + zLPF;
				zLPF = ytemp[i] * bCoef - iir_a * out;
				ytemp[i] = out;
			}
			left = 0;
			right = (cm->prepad + cm->halfLen + cm->pospad - 1 + 2 * 3 - 1);
			while (left < right)
			{
				double tmp = ytemp[left];
				ytemp[left++] = ytemp[right];
				ytemp[right--] = tmp;
			}
			memcpy(thetas1, ytemp + 3, (cm->prepad + cm->halfLen + cm->pospad - 1) * sizeof(double));
			comp_arena_forget(&arena, ytemp);
		free(ytemp);
			for (i = 0; i < (cm->prepad + cm->halfLen + cm->pospad - 1); i++)
			{
				double sigmas = (thetas1[i] / cm->fftLen) / oct / M_PI * cm->fftLen;
				double mp = exp(-137 / (100 * sigmas));
				double a1 = 2.0 * cos(fnc1(sigmas) / sigmas) * mp;
				double a[3] = { 1.0, -a1, mp * mp };
				b[i] = a[0] + a[1] + a[2];
				c1[i] = 2.0 - a1;
				c2[i] = b[i] / c1[i];
			}
			//for (i = 0; i < cm->prepad + cm->halfLen + cm->pospad - 1; i++)
			//	printf("%d %1.14lf %1.14lf %1.14lf\n", i + 1, b[i], c1[i], c2[i]);
		}
		double meaTheta = 0.0;
		for (i = 0; i < cm->prepad + cm->halfLen + cm->pospad - 1; i++)
			meaTheta += thetas1[i];
		meaTheta /= (cm->prepad + cm->halfLen + cm->pospad - 1);
		char flat = 0;
		for (i = 0; i < cm->prepad + cm->halfLen + cm->pospad - 1; i++)
		{
			if (fabs(thetas1[i] - meaTheta) < DBL_EPSILON)
			{
				flat = 1;
				break;
			}
		}
		double *mSineTab = (double *)comp_arena_malloc(&arena, cm->fftLen * sizeof(double));
		if (!mSineTab) { comp_arena_free_all(&arena); return -1; }
		LLsinHalfTbl(mSineTab, cm->fftLen);
		unsigned int xlen = cm->fftLen + ((cm->ovpCount - 1) - 1) * cm->ovpLen;
		double *systemImpulse = (double *)comp_arena_malloc(&arena, xlen * sizeof(double));
		if (!systemImpulse) { comp_arena_free_all(&arena); return -1; }
		memset(systemImpulse, 0, xlen * sizeof(double));
		double *tmpreal = (double *)comp_arena_malloc(&arena, cm->halfLen * sizeof(double));
		if (!tmpreal) { comp_arena_free_all(&arena); return -1; }
		double *tmpimag = (double *)comp_arena_malloc(&arena, cm->halfLen * sizeof(double));
		if (!tmpimag) { comp_arena_free_all(&arena); return -1; }
		double *tmpspecHannReal = (double *)comp_arena_malloc(&arena, (cm->prepad + cm->halfLen + cm->pospad - 1) * sizeof(double));
		if (!tmpspecHannReal) { comp_arena_free_all(&arena); return -1; }
		double *tmpspecHannImag = (double *)comp_arena_malloc(&arena, (cm->prepad + cm->halfLen + cm->pospad - 1) * sizeof(double));
		if (!tmpspecHannImag) { comp_arena_free_all(&arena); return -1; }
		cplxDouble *tmCplx = (cplxDouble *)comp_arena_malloc(&arena, (cm->prepad + cm->halfLen + cm->pospad - 1) * sizeof(cplxDouble));
		if (!tmCplx) { comp_arena_free_all(&arena); return -1; }
		double *fftBuf = (double *)comp_arena_malloc(&arena, cm->fftLen * sizeof(double));
		if (!fftBuf) { comp_arena_free_all(&arena); return -1; }
		for (j = 0; j < cm->ovpCount - 1; j++)
		{
			unsigned int stepSize1 = (cm->fftLen - cm->ovpLen * (j + 1)) % cm->fftLen;
			unsigned int stepSize = (cm->fftLen - cm->ovpLen * (j + 1) - cm->fftLen / 2 - 1) % cm->fftLen;
			double cons1 = stepSize * 2 * M_PI / (double)cm->fftLen;
			double anawnd = cm->analysisWnd[stepSize1 - 1];
			for (i = 0; i < cm->halfLen; i++)
			{
				double idx = -cons1 * i;
				tmpspecHannReal[i + cm->prepad] = anawnd * cos(idx);
				tmpspecHannImag[i + cm->prepad] = anawnd * sin(idx);
			}
			for (i = 0; i < cm->prepad; ++i)
			{
				tmpspecHannReal[cm->prepad - i - 1] = tmpspecHannReal[cm->prepad + i + 1];
				tmpspecHannImag[cm->prepad - i - 1] = -tmpspecHannImag[cm->prepad + i + 1];
			}
			for (i = 0; i < cm->pospad - 1; ++i)
			{
				tmpspecHannReal[cm->prepad + cm->halfLen + cm->pospad - i - 2] = tmpspecHannReal[cm->prepad + cm->halfLen - cm->pospad + i];
				tmpspecHannImag[cm->prepad + cm->halfLen + cm->pospad - i - 2] = -tmpspecHannImag[cm->prepad + cm->halfLen - cm->pospad + i];
			}
			// LTV Gaussian
			cplxDouble z1, z2, o, st;
			z1.real = z1.imag = 0;
			z2.real = z2.imag = 0;
			for (i = 0; i < cm->prepad + cm->halfLen + cm->pospad - 1; i++)
			{
				o.real = tmpspecHannReal[i] - z1.real - z2.real;
				o.imag = tmpspecHannImag[i] - z1.imag - z2.imag;
				st.real = c2[i] * z1.real;
				st.imag = c2[i] * z1.imag;
				tmCplx[i].real = b[i] * o.real + 2 * st.real + z2.real;
				tmCplx[i].imag = b[i] * o.imag + 2 * st.imag + z2.imag;
				z2.real = z2.real + st.real;
				z2.imag = z2.imag + st.imag;
				z1.real = z1.real + c1[i] * o.real;
				z1.imag = z1.imag + c1[i] * o.imag;
			}
			z1.real = z1.imag = 0;
			z2.real = z2.imag = 0;
			for (i = cm->prepad + cm->halfLen + cm->pospad - 1; i-- > 0; )
			{
				o.real = tmCplx[i].real - z1.real - z2.real;
				o.imag = tmCplx[i].imag - z1.imag - z2.imag;
				st.real = c2[i] * z1.real;
				st.imag = c2[i] * z1.imag;
				tmpspecHannReal[i] = b[i] * o.real + 2 * st.real + z2.real;
				tmpspecHannImag[i] = b[i] * o.imag + 2 * st.imag + z2.imag;
				z2.real = z2.real + st.real;
				z2.imag = z2.imag + st.imag;
				z1.real = z1.real + c1[i] * o.real;
				z1.imag = z1.imag + c1[i] * o.imag;
			}
			//for (i = 0; i < cm->prepad + cm->halfLen + cm->pospad - 1; ++i)
			//	printf("%d %1.14lf %1.14lf\n", i + 1, tmpspecHannReal[i], tmpspecHannImag[i]);
			for (i = cm->prepad; i < cm->prepad + cm->halfLen; ++i)
			{
				tmpspecHannReal[i - cm->prepad] = tmpspecHannReal[i] * cm->corrF[i - cm->prepad];
				tmpspecHannImag[i - cm->prepad] = tmpspecHannImag[i] * cm->corrF[i - cm->prepad];
			}
			tmpspecHannImag[0] = tmpspecHannImag[cm->halfLen - 1] = 0;
			double *reTar = tmpreal;
			double *imTar = tmpimag;
			double *reSrc = tmpspecHannReal;
			double *imSrc = tmpspecHannImag;
			// Inverse transform
			for (k = 0; k < reqSynthesisWnd; k++)
			{
				reTar[0] = (reSrc[0] * 2.0 + reSrc[1] + reSrc[1]) / 4.0; // DC
				imTar[0] = 0.0; // DC
				for (i = 1; i < cm->halfLen - 1; i++)
				{
					reTar[i] = (reSrc[i] * 2.0 + reSrc[i - 1] + reSrc[i + 1]) / 4.0;
					imTar[i] = (imSrc[i] * 2.0 + imSrc[i - 1] + imSrc[i + 1]) / 4.0;
				}
				reTar[cm->halfLen - 1] = (reSrc[cm->halfLen - 1] * 2.0 + reSrc[cm->halfLen - 2] + reSrc[cm->halfLen - 2]) / 4.0; // Nyquist
				imTar[cm->halfLen - 1] = 0.0;
				double *retmp = reSrc;
				double *imtmp = imSrc;
				reSrc = reTar;
				imSrc = imTar;
				reTar = retmp;
				imTar = imtmp;
			}
			fftBuf[0] = reSrc[0];
			for (i = 1; i < cm->halfLen; i++)
			{
				unsigned int symIdx = cm->fftLen - i;
				unsigned int bitRevFwd = cm->mBitRev[i];
				unsigned int bitRevSym = cm->mBitRev[symIdx];
				fftBuf[bitRevFwd] = reSrc[i] + (-imSrc[i]);
				fftBuf[bitRevSym] = reSrc[i] - (-imSrc[i]);
			}
			//for (i = 0; i < cm->halfLen; ++i)
			//	printf("%d %1.14lf %1.14lf\n", i + 1, tmpreal[i], tmpimag[i]);
			discreteHartleyTransform(fftBuf, cm->fftLen, mSineTab);
			double *ptr = systemImpulse + j * cm->ovpLen;
			for (i = 0; i < cm->fftLen; ++i)
				ptr[i] += fftBuf[idxfftshift[i]] / cm->fftLen;
		}
		double *truncatedSystemImpulse = (double *)comp_arena_malloc(&arena, (cm->fftLen + 1) * sizeof(double));
		if (!truncatedSystemImpulse) { comp_arena_free_all(&arena); return -1; }
		if (cm->ovpLen != NFFTDIV2)
		{
			xlen = (cm->fftLen - cm->ovpLen) - ((cm->fftLen - cm->ovpLen) - (cm->fftLen / 2)) + 1;
			memcpy(truncatedSystemImpulse, systemImpulse + (cm->fftLen - cm->ovpLen) - (cm->fftLen / 2) - 1, xlen * sizeof(double));
		}
		else
		{
			xlen = cm->fftLen - cm->ovpLen;
			truncatedSystemImpulse[0] = 0;
			memcpy(truncatedSystemImpulse + 1, systemImpulse, xlen * sizeof(double));
		}
		for (i = 0; i < NFFTDIV2; i++)
			truncatedSystemImpulse[cm->halfLen + i] = truncatedSystemImpulse[cm->halfLen - 2 - i];
		double *truncatedSystemImpulseptr = truncatedSystemImpulse + 1;
		for (i = 0; i < cm->fftLen; i++)
			fftBuf[cm->mBitRev[i]] = truncatedSystemImpulseptr[i];
		discreteHartleyTransform(fftBuf, cm->fftLen, mSineTab);
		double *impulseSpectrum = (double *)comp_arena_malloc(&arena, cm->halfLen * sizeof(double));
		if (!impulseSpectrum) { comp_arena_free_all(&arena); return -1; }
		impulseSpectrum[0] = fftBuf[0];
		unsigned int symIdx;
		double mm = fftBuf[0];
		for (i = 1; i < cm->halfLen; i++)
		{
			symIdx = cm->fftLen - i;
			impulseSpectrum[i] = hypot(fftBuf[i] + fftBuf[symIdx], -(fftBuf[i] - fftBuf[symIdx])) * 0.5;
			mm += impulseSpectrum[i];
		}
		if (flat)
		{
			mm = 1.0 / (mm / cm->halfLen);
			for (i = 0; i < cm->halfLen; i++)
				cm->corrF[i] = (float)mm;
		}
		else
		{
			for (i = 0; i < cm->halfLen; i++)
				cm->corrF[i] = (float)(1.0 / impulseSpectrum[i]);
		}
		double *synth_win = (double *)comp_arena_malloc(&arena, cm->fftLen * sizeof(double));
		if (!synth_win) { comp_arena_free_all(&arena); return -1; }
		memset(synth_win, 0, cm->fftLen * sizeof(double));
		genWndDBL(synth_win + cm->fftLen / 2 - cm->ovpLen, cm->ovpLen * 2, "hann");
		double *tmpWnd = (double *)comp_arena_malloc(&arena, cm->fftLen * sizeof(double));
		if (!tmpWnd) { comp_arena_free_all(&arena); return -1; }
		for (i = 0; i < cm->fftLen; i++)
			tmpWnd[i] = synth_win[i] * cm->analysisWnd[i];
		xlen = cm->fftLen + (cm->ovpCount * 2 - 1) * cm->ovpLen;
		double *correctionWndHF = (double *)comp_arena_malloc(&arena, xlen * sizeof(double));
		if (!correctionWndHF) { comp_arena_free_all(&arena); return -1; }
		memset(correctionWndHF, 0, xlen * sizeof(double));
		for (j = 0; j < cm->ovpCount * 2; j++)
		{
			double *ptr = correctionWndHF + j * cm->ovpLen;
			for (i = 0; i < cm->fftLen; ++i)
				ptr[i] += tmpWnd[i];
		}
		double *wndValidPart1 = synth_win + (cm->fftLen / 2 - cm->ovpLen);
		double *wndValidPart2 = correctionWndHF + (cm->fftLen - cm->ovpLen) + (cm->fftLen / 2 - cm->ovpLen);
		for (j = 0; j < cm->ovpLen * 2; j++)
			cm->synthesisWnd[j] = (float)((wndValidPart1[j] / wndValidPart2[j]) / (cm->fftLen * 2.0));
		/*FILE *fpp = fopen("dd.dat", "wb");
		fwrite(cm->synthesisWnd, sizeof(float), cm->ovpLen * 2, fpp);
		fclose(fpp);*/
		/*FILE *fpp = fopen("dd.dat", "wb");
		fwrite(cm->corrF, sizeof(float), cm->halfLen, fpp);
		fclose(fpp);*/
		for (i = 0; i < cm->prepad + cm->halfLen + cm->pospad - 1; i++)
		{
			cm->gauss_b[i] = (float)b[i];
			cm->gauss_c1[i] = (float)c1[i];
			cm->gauss_c2[i] = (float)c2[i];
		}
		free(thetas1);
		free(synWnd);
		free(analysisWnd);
		free(b);
		free(c1);
		free(c2);
		free(digw);
		free(hHopPt);
		free(mSineTab);
		free(systemImpulse);
		free(tmpreal);
		free(tmpimag);
		free(tmpspecHannReal);
		free(tmpspecHannImag);
		free(tmCplx);
		free(fftBuf);
		free(truncatedSystemImpulse);
		free(impulseSpectrum);
		free(synth_win);
		free(tmpWnd);
		free(correctionWndHF);
	}
	else if (tfresolution == 1)
	{
		memcpy(cm->gauss_b, prec_b, sizeof(prec_b));
		memcpy(cm->gauss_c1, prec_c1, sizeof(prec_c1));
		memcpy(cm->gauss_c2, prec_c2, sizeof(prec_c2));
		memcpy(cm->corrF, prec_corrF, sizeof(prec_corrF));
		cm->scalarGain = (float)(1.0 / cm->fftLen / 2.0);
	}
	free(idxfftshift);
	if (tfresolution == 3)
	{
		// Time domain method
		double fb_bwERBs = 3.0;
		double fb_lowFreqHz = 40.0;
		double fb_highFreqHz = 20000.0;
#define freq2erb(freq) (9.265 * log(1.0 + freq / (24.7 * 9.265)))
#define erb2freq(erb) (24.7 * 9.265 * (exp(erb / 9.265) - 1))
		double ERBS[DYN_BANDS_GAMMATONE];
		linspace(ERBS, DYN_BANDS_GAMMATONE, freq2erb(fb_lowFreqHz), freq2erb(fb_highFreqHz));
		memset(cm->Zre, 0, DYN_BANDS_GAMMATONE * 2 * sizeof(float));
		memset(cm->Zim, 0, DYN_BANDS_GAMMATONE * 2 * sizeof(float));
		for (i = 0; i < DYN_BANDS_GAMMATONE; i++)
		{
			cm->gmtFreq[i] = erb2freq(ERBS[i]);
			gammatoneAPFirstOrder(cm->gmtFreq[i], fs, fb_bwERBs, &cm->bRe[i], &cm->aRe[i], &cm->aIm[i]);
		}
		memcpy(cm->freq3 + 1, cm->gmtFreq, sizeof(cm->gmtFreq));
		cm->freq3[0] = 0.0f;
		cm->freq3[DYN_BANDS_GAMMATONE + 1] = fs * 0.5f;
		float *fq = cm->freq3 + 1;
		HSHOSVF2ndPrecompute(fs, fq[0], cm->trigo);
		for (unsigned int sb = 1; sb < DYN_BANDS_GAMMATONE - 1; sb++)
		{
			double designFreq = (fq[sb + 1] + fq[sb]) * 0.5;
			HSHOSVF2ndPrecompute(fs, designFreq, cm->trigo + sb * 4);
		}
		HSHOSVF2nd(0, 0, &cm->c1[0], &cm->c2[0], &cm->d0[0], &cm->d1[0], &cm->overallGain, cm->trigo);
		for (i = 1; i < DYN_BANDS_GAMMATONE - 1; i++)
			HSHOSVF2ndNoOverallGain(0, &cm->c1[i], &cm->c2[i], &cm->d0[i], &cm->d1[i], cm->trigo + i * 4);
		cm->updatePerNSmps = 2;
		cm->dsSm = 1.0f / (1.0f + cm->updatePerNSmps);
		cm->alpha = 0.5f / cm->updatePerNSmps;
	}
	return 0;
}
/* [PATCHED-AuraDSP P-018 B1-c] comp 影子槽机制（替代 Z13 的 jdsp_lock 全程互斥）。
 *
 * 背景（全量审查 B1/P0）：CompressorSetParam(forceRefresh=1) 在控制线程做
 * FFTCompanderInit 全量重算，而 kAuraStages comp lock=1 令 RT 的 stage_comp
 * 每块取同一把 jdsp_lock ⇒ 重建期间音频整段卡死。Z13（2026-10-23）只修了
 * 「控制侧重置 vs RT 消耗」的数据竞争（拖 comp.gain 滑块即崩的 minidump），
 * 没有修等待时长——参数频调时 RT 反复阻塞在 EnterCriticalSection。
 *
 * 设计（P-006 mEQ → B1-a liveprog → B1-b ddc 同范式）：
 *   - JamesDSPLib 预分配 AURA_COMP_SLOTS(2) 个 CompSlot（1 活动 + 1 影子，
 *     控制侧构建由 ctrl_mutex 串行且单 RT 线程至多一个 comp 调用在途，
 *     故一个影子槽足够），compActive 指向当前活动快照；
 *   - 控制线程全量拷贝活动快照到影子槽后重建（Init/参数/曲线），成功后
 *     原子换 compActive 指针；RT 块首只读一次指针，块内不碰换出实例；
 *   - 拷贝正确性由「验证重试」保证：RT 只写活动槽，若拷贝期间有 comp
 *     调用进入/离开（compInFlight 非零或 compProcCount 变化），本次拷贝
 *     可能撕裂，作废重拷（影子槽写入与 RT 零交集，重拷无副作用）；
 *   - 选槽在途守卫双条件（任一满足即可复用换下的槽）：
 *     a) compInFlight == 0——无任何在途 comp 调用（RT 入口原子 +1/出口
 *        -1；x86 TSO + lock 前缀全屏障下，控制侧读到的 0 严谨证明无调用
 *        持有旧快照）。覆盖音频停流（compProcCount 冻结）时的连续提交；
 *     b) compProcCount >= retiredAt——换下后至少跑满 1 个音频块。
 *   - 两条件皆不满足（RT 卡在长块内）时控制侧有界等待（500ms 墙钟，
 *     Sleep(1) 实际粒度 5-15ms 故按时间收敛），仍无槽返回 -4（引擎忙，
 *     已发布声道继续使用新快照，未发布声道保持旧快照；调用方保留刷新
 *     请求并重试），绝不退化到活动槽原地重建——那会与 RT 竞争（UAF）；
 *   - stage_comp 的 lock 标志随之置 0：RT 不再为 comp 取锁。
 */
#include <time.h>
#ifdef _WIN32
#include <intrin.h>
#else
#include <sched.h>
#endif
#define kCompSlotWaitMs 500
/* 自旋预算（轮）：RT 块间隙通常在百微秒级，先自旋可避免 Sleep(1) 的
 * 5-15ms 实际粒度把控制线程拖垮（B1-c 实测：纯 Sleep 重试下 comp 参数
 * 提交从 Z13 时代的 ~17ms/次劣化到 ~285ms/次）。超预算后回落 Sleep(1)，
 * 总墙钟仍受 kCompSlotWaitMs 收敛。 */
#define kCompSlotSpinCount 60000

/* RT 在途计数（x86：lock 前缀即全屏障；POSIX：__sync 内建） */
static long comp_inflight_inc(volatile long *p)
{
#ifdef _WIN32
	return _InterlockedIncrement(p);
#else
	return __sync_add_and_fetch((long*)p, 1);
#endif
}
static long comp_inflight_dec(volatile long *p)
{
#ifdef _WIN32
	return _InterlockedDecrement(p);
#else
	return __sync_sub_and_fetch((long*)p, 1);
#endif
}
static long comp_inflight_load(volatile long *p)
{
#ifdef _WIN32
	/* cmpxchg 同值：带 lock 前缀的读，防编译器重排 + 全屏障 */
	return _InterlockedCompareExchange(p, 0, 0);
#else
	return __sync_val_compare_and_swap((long*)p, 0, 0);
#endif
}
static double comp_now_ms(void)
{
#ifdef _WIN32
	return (double)GetTickCount64();
#else
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1000000.0;
#endif
}
static void comp_sleep_ms(unsigned int ms)
{
#ifdef _WIN32
	Sleep(ms);
#else
	struct timespec ts;
	ts.tv_sec = 0;
	ts.tv_nsec = (long)ms * 1000000L;
	nanosleep(&ts, 0);
#endif
}
static void comp_yield(void)
{
#ifdef _WIN32
	YieldProcessor();
#else
	sched_yield();
#endif
}
/* 选构建目标槽：非活动 + 在途守卫通过（双条件任一满足）：
 *   a) compInFlight == 0（无在途调用，覆盖音频停流时 procCount 冻结）；
 *   b) compProcCount >= retiredAt（换下后跑满 1 块）。
 * 返回槽下标；无可用槽返回 -1（RT 卡在长块内的极端场景）。 */
/* [PATCHED-AuraDSP P-034] 选构建目标槽：非活动 + 在途守卫通过（双条件任一满足）：
 *   a) compInFlight == 0（无在途调用，覆盖音频停流时 procCount 冻结）；
 *   b) compProcCount >= retiredAt（换下后跑满 1 块）。
 * 返回槽下标；无可用槽返回 -1（RT 卡在长块内的极端场景）。 */
static int CompressorPickSlot(JamesDSPLib *jdsp)
{
	const long inFlight = comp_inflight_load(&jdsp->compInFlight);
	for (int i = 0; i < AURA_COMP_SLOTS; ++i)
	{
		CompSlot *s = &jdsp->compSlots[i];
		int isActive = 0;
		/* [P-123] 两率集活动指针都不可选作影子（含同率别名槽）。 */
		for (int r = 0; r < AURA_COMP_RATE_SETS && !isActive; ++r)
		for (int k = 0; k < AURA_COMP_CHANNELS; ++k)
		{
			if (&s->cm == comp_active_load(jdsp, r, k)) { isActive = 1; break; }
		}
		if (isActive)
			continue;
	if (inFlight != 0 && aura_u64_load_relaxed(&s->retiredAt) != 0 &&
	    aura_u64_load_relaxed(&jdsp->compProcCount) <
	        aura_u64_load_relaxed(&s->retiredAt))
			continue;
		return i;
	}
	return -1;
}
/* 选槽 + 自旋优先的有界等待（墙钟总上界 kCompSlotWaitMs）。 */
static int CompressorPickSlotWait(JamesDSPLib *jdsp, double deadline)
{
	int slot = CompressorPickSlot(jdsp);
	if (slot >= 0)
		return slot;
	for (unsigned int spin = 0; spin < kCompSlotSpinCount; ++spin)
	{
		comp_yield();
		slot = CompressorPickSlot(jdsp);
		if (slot >= 0)
			return slot;
	}
	for (;;)
	{
		comp_sleep_ms(1);
		slot = CompressorPickSlot(jdsp);
		if (slot >= 0)
			return slot;
		if (comp_now_ms() >= deadline)
			return -1;
	}
}
/* 状态携带集：RT 演化、且本次构建不会重写的字段。两份构建路径都适用：
 *  - tfres>=3 增益平滑/系数斜坡/合成滤波器状态（Init(tfres3) 只重置
 *    Zre/Zim，这些一律不重置，必须延续否则每次调参都可闻重启）；
 *  - STFT 在途簿记 + 环形缓冲 + oldBuf 谱包络（Init 会重置；非 Init
 *    构建——legacy SetGain 路径——必须延续）；
 *  - d0/d1/c1/c2/overallGain：Init(tfres3) 会写，非 Init 构建需延续；
 *  - freq2/gains2：控制侧写、RT 不碰（源稳定），随军队列保持一致，
 *    供 cpy=0 的曲线重算使用。
 * 必须一致拷贝 ⇒ 验证重试（RT 只写活动槽，重拷与 RT 零交集）。 */
static void CompressorCarryState(FFTCompander *dst, const FFTCompander *src)
{
	dst->mInputPos = src->mInputPos;
	dst->mInputSamplesNeeded = src->mInputSamplesNeeded;
	dst->mOutputBufferCount = src->mOutputBufferCount;
	dst->mOutputReadSampleOffset = src->mOutputReadSampleOffset;
	memcpy(dst->mInput, src->mInput, sizeof(src->mInput));
	memcpy(dst->buffer, src->buffer, sizeof(src->buffer));
	memcpy(dst->oldBuf, src->oldBuf, sizeof(src->oldBuf));
	memcpy(dst->Zre, src->Zre, sizeof(src->Zre));
	memcpy(dst->Zim, src->Zim, sizeof(src->Zim));
	memcpy(dst->interpolatedGain, src->interpolatedGain, sizeof(src->interpolatedGain));
	memcpy(dst->diffGain, src->diffGain, sizeof(src->diffGain));
	dst->updateIdx = src->updateIdx;
	memcpy(dst->c1step, src->c1step, sizeof(src->c1step));
	memcpy(dst->c2step, src->c2step, sizeof(src->c2step));
	memcpy(dst->d0step, src->d0step, sizeof(src->d0step));
	memcpy(dst->d1step, src->d1step, sizeof(src->d1step));
	dst->overallGainstep = src->overallGainstep;
	memcpy(dst->d0, src->d0, sizeof(src->d0));
	memcpy(dst->d1, src->d1, sizeof(src->d1));
	memcpy(dst->c1, src->c1, sizeof(src->c1));
	memcpy(dst->c2, src->c2, sizeof(src->c2));
	dst->overallGain = src->overallGain;
	memcpy(dst->z1_AL, src->z1_AL, sizeof(src->z1_AL));
	memcpy(dst->z2_AL, src->z2_AL, sizeof(src->z2_AL));
	memcpy(dst->z1_AR, src->z1_AR, sizeof(src->z1_AR));
	memcpy(dst->z2_AR, src->z2_AR, sizeof(src->z2_AR));
	memcpy(dst->freq2, src->freq2, sizeof(src->freq2));
    memcpy(dst->gains2, src->gains2, sizeof(src->gains2));
}

/* [PATCHED-AuraDSP P-112] mOutputBuffer 是 4 个 hop 槽的“读取顺序”指针，不是恒等数组：
 * 每读掉一个 hop 会旋转该数组（见 process 的 moveToEnd 路径）。
 * 非 Init 提交复制活动快照后必须保留这个置换，否则新槽按 identity
 * 重绑会把最旧的 hop 当下一块读出，并覆盖真正在途 hop。
 * [PATCHED-AuraDSP P-117] 调用方必须在 seqlock 验证窗内调用本函数
 * （见 CompressorCopyActive）：src 是 RT 正在旋转的活动槽，窗外读取
 * 会撕裂置换（重复/丢失 hop）。 */
static void CompressorCarryOutputOrder(FFTCompander *dst,
                                        const FFTCompander *src)
{
	const uintptr_t base = (uintptr_t)&src->buffer[0][0];
	const uintptr_t end = base + sizeof(src->buffer);
	const size_t stride = sizeof(src->buffer[0]);
	for (int i = 0; i < MAX_OUTPUT_BUFFERS_DRS; ++i)
	{
		const uintptr_t p = (uintptr_t)src->mOutputBuffer[i];
		if (p >= base && p < end && ((p - base) % stride) == 0)
		{
			const size_t row = (size_t)((p - base) / stride);
			dst->mOutputBuffer[i] = &dst->buffer[row][0];
		}
		else
		{
			dst->mOutputBuffer[i] = &dst->buffer[i][0];
		}
	}
}
/* 影子槽装载：initWillRun=1 时只带状态携带集（Init 会重算全部表/簿记，
 * 省掉 1.19MB 全量拷贝）；initWillRun=0 时先全量带入表与 scratch——
 * 表为 RT 只读（控制写）故源稳定，scratch 撕裂无害（每帧写前必读，与
 * 当前实现 Init 后残留上帧数据同类不变量），状态字段再由携带集修正。
 * 返回 1=本声道装载完成；-4=墙钟超限或活动快照缺失（本声道不发布；
 * 先前声道可能已发布，调用方不得假定全事务回滚）。 */
static int CompressorCopyActive(CompSlot *dst, JamesDSPLib *jdsp, FFTCompander *active, double deadline, char initWillRun)
{
	if (!active) return -4;
	FFTCompander *cm = &dst->cm;
	/* pch.s 是本槽构造时分配的私有插针数组（ierper 含堆指针，跨槽别名会
	 * 双释放）；mOutputBuffer 末尾重绑到本槽 buffer[]（防指向活动槽）。 */
	double *ownS = cm->pch.s;
	if (!initWillRun)
		memcpy(cm, active, sizeof(FFTCompander));
	cm->pch.s = ownS;
	for (unsigned int spin = 0;; ++spin)
	{
		if (comp_inflight_load(&jdsp->compInFlight) == 0)
		{
			const uint64_t pc1 = aura_u64_load_relaxed(&jdsp->compProcCount);
			CompressorCarryState(cm, active);
			/* [PATCHED-AuraDSP P-117] RV22-ENG-10：mOutputBuffer 置换
			 * 读取必须与 CarryState 同处 seqlock 验证窗内（复核之前）。
			 * 旧实现先复核 pc/inFlight 再读 RT 旋转的指针数组，复核与
			 * 读取之间 RT 开新块旋转数组即撕裂置换（重复/丢失 hop），
			 * 正是 P-112 要修问题的残留窗口。现窗内只要 RT 开过块
			 * （pc 变）或仍在途（inFlight≠0），整份拷贝作废、走既有
			 * 有界重试（spin→sleep→deadline 返回 -4）；控制侧不取锁、
			 * 不阻塞 RT。identity 重绑只写影子槽，与 RT 零交集，
			 * 一并移入窗内保持单出口。 */
			if (initWillRun)
			{
				for (int i = 0; i < MAX_OUTPUT_BUFFERS_DRS; ++i)
					cm->mOutputBuffer[i] = cm->buffer[i];
			}
			else
			{
				CompressorCarryOutputOrder(cm, active);
			}
			const uint64_t pc2 = aura_u64_load_relaxed(&jdsp->compProcCount);
			if (pc1 == pc2 && comp_inflight_load(&jdsp->compInFlight) == 0)
				return 1;
		}
		if (spin < kCompSlotSpinCount)
		{
			comp_yield();
			continue;
		}
		comp_sleep_ms(1);
		if (comp_now_ms() >= deadline)
			return -4;
	}
}
/* [PATCHED-AuraDSP P-112] 时间常数系数：只依赖 attackT/releaseT 与路径率，不重建 FFT/OLA。 */
static void CompressorApplyTimeFacs(FFTCompander *cm, float fs)
{
	if (cm->tfresolution < 3)
	{
		cm->attack_fac = comp_time_fac(cm->attackT, cm->spectralRate);
		cm->release_fac = comp_time_fac(cm->releaseT, cm->spectralRate);
	}
	else if (cm->tfresolution == 3)
	{
		cm->attack_fac = comp_time_fac(cm->attackT, fs);
		cm->release_fac = comp_time_fac(cm->releaseT, fs);
	}
}

/* [PATCHED-AuraDSP P-126] granularity 0..4 统一映射表（RV22-ENG B-12）：
 * 基线 tfresolution>=3 的 rate 缩放缺少 granularity==2 分支（落到 1.0），
 * 且两处映射各自手写；统一为单表后 2 档 rateScale 由 1.00 改为 0.99
 * （owner 2026-12-25 裁定 A 接受），avgBW 0..4 不变，越界索引钳到 0..4。 */
typedef struct
{
	double avgBW;
	float rateScale;
} CompGranularityMap;

static const CompGranularityMap kCompGranularityMap[5] = {
	{ 1.65, 0.90f },
	{ 1.45, 0.95f },
	{ 1.20, 0.99f },
	{ 1.15, 1.00f },
	{ 1.08, 1.00f },
};

static int CompressorGranularityIndex(int granularity)
{
	if (granularity < 0)
		return 0;
	if (granularity > 4)
		return 4;
	return granularity;
}

/* 参数尾差（FFTCompanderInit 之后）：fgt_fac / avgBW（与原 SetParam 同式） */
static void CompressorApplyParamTail(FFTCompander *cm, float fs)
{
	CompressorApplyTimeFacs(cm, fs);
	if (cm->tfresolution < 3)
	{
		const CompGranularityMap *map =
			&kCompGranularityMap[CompressorGranularityIndex(cm->granularity)];
		FFTCompanderSetavgBW(cm, map->avgBW);
	}
}
/* 增益曲线尾差：端点补齐 + pchip 重绑 + DREmult/headRoomdB 重算
 * （与原 SetGain 同式，fs 由调用方从 jdsp 传入） */
static void CompressorApplyCurve(FFTCompander *cm, float fs)
{
	/* RV27-F-04：逐段权重功能取消，曲线统一按标准压制 -1.0 构建。 */
	for (int i = 0; i < NUMPTS_DRS; ++i)
		cm->gains2[i + 1] = -1.0;
	cm->freq2[0] = 0.0;
	cm->gains2[0] = cm->gains2[1];
	cm->freq2[NUMPTS_DRS + 1] = 24000.0;
	cm->gains2[NUMPTS_DRS + 1] = cm->gains2[NUMPTS_DRS];
	pchip(&cm->pch, cm->freq2, cm->gains2, NUMPTS_DRS + 2, 1, 1);
	unsigned int specLen = *((unsigned int *)(cm->octaveSmooth));
	float reciprocal = *((float *)(cm->octaveSmooth + sizeof(unsigned int)));
	unsigned int lpLen = *((unsigned int *)(cm->octaveSmooth + sizeof(unsigned int) + sizeof(float)));
	float *lv1 = (float *)(cm->octaveSmooth + sizeof(unsigned int) + sizeof(float) + sizeof(unsigned int) + (lpLen << 1) * sizeof(unsigned int) + lpLen * sizeof(float));
	float *lv2 = (float *)(cm->octaveSmooth + sizeof(unsigned int) + sizeof(float) + sizeof(unsigned int) + (lpLen << 1) * sizeof(unsigned int) + lpLen * sizeof(float) + (lpLen + 3) * sizeof(float));
	if (cm->tfresolution < 3)
	{
		for (int i = 0; i < HALFWNDLEN_DRS; i++)
		/* [L-2 2026-12-22] 曲线节点 i 是真实 FFT bin，频率应为
		 * i*fs/fftLen；旧实现多乘 0.25，把经典 7 段轴压成 4×。 */
		cm->DREmultUniform[i] = getValueAt(&cm->pch.cb, i * fs / cm->fftLen);
		if (!cm->noGridDownsampling)
			ShrinkGridSpectralInterpolator(cm->octaveSmooth, cm->procUpTo, cm->DREmultUniform, cm->DREmult);
		else
			memcpy(cm->DREmult, cm->DREmultUniform, cm->procUpTo * sizeof(float));
		cm->headRoomdB = 10.0f;
		if (!cm->noGridDownsampling)
		{
			for (int i = 0; i < cm->smallGridSize; i++)
			{
				if (cm->DREmult[i] < -1.2)
					cm->DREmult[i] = -1.2;
				if (cm->DREmult[i] > 1.2)
					cm->DREmult[i] = 1.2;
				if (cm->headRoomdB < cm->DREmult[i] * 12.0f)
					cm->headRoomdB = cm->DREmult[i] * 12.0f;
			}
		}
		else
		{
			for (int i = 0; i < cm->procUpTo; i++)
			{
				if (cm->DREmult[i] < -1.2)
					cm->DREmult[i] = -1.2;
				if (cm->DREmult[i] > 1.2)
					cm->DREmult[i] = 1.2;
				if (cm->headRoomdB < cm->DREmult[i] * 12.0f)
					cm->headRoomdB = cm->DREmult[i] * 12.0f;
			}
		}
	}
	else
	{
		float avgGain = 0.0f;
		for (int i = 0; i < DYN_BANDS_GAMMATONE; i++)
		{
			cm->DREmult[i] = getValueAt(&cm->pch.cb, cm->gmtFreq[i]);
			if (cm->DREmult[i] < -1.2)
				cm->DREmult[i] = -1.2;
			if (cm->DREmult[i] > 1.2)
				cm->DREmult[i] = 1.2;
			avgGain += cm->DREmult[i];
		}
		avgGain /= DYN_BANDS_GAMMATONE;
		const float oX[11] = { -1.2, -0.8, -0.6, -0.4, -0.2, 0.0, 0.2, 0.4, 0.6, 0.8, 1.2 };
		const float oY[11] = {  0.05, 0.09, 0.15, 0.17, 0.2, 0.25, 0.1, 0.05, 0.008, 0.005, 0.003 };
		float rate = lerp1DNoExtrapo(avgGain, oX, oY, 11);
		const CompGranularityMap *map =
			&kCompGranularityMap[CompressorGranularityIndex(cm->granularity)];
		rate *= map->rateScale;
		cm->alpha = rate / cm->updatePerNSmps;
		cm->headRoomdB = 10.0f;
		for (int i = 0; i < DYN_BANDS_GAMMATONE; i++)
			if (cm->headRoomdB < cm->DREmult[i] * 12.0f)
				cm->headRoomdB = cm->DREmult[i] * 12.0f;
	}
}
/* [PATCHED-AuraDSP P-034] 逐声道重建提交：遍历 8 个声道活动槽。
 * 每个声道重建后立即发布，不是八声道全事务；后续声道返回 -4 时
 * 不回滚先前已发布声道，调用方须保留刷新请求并在重试中继续收敛。
 * [PATCHED-AuraDSP P-070] 频段表构建率改由调用方显式传入 tableFs：
 * 立体声路径传 jdsp->fs（ASRC 工作率），离散 MC 路径传设备率——
 * comp_process_mc 在设备率上直跑 compander，表若按工作率构建，
 * 96k/192k 下整张频段图按率比错位（ENG-1 / C-04 残留）。 */
int CompressorCommit(JamesDSPLib *jdsp, int rateIdx, float tableFs, int granularity,
                     int tfresolution, float thresholdDb, float ratio, float kneeDb,
                     float mix, float attackT, float releaseT, float scHpfHz,
                     unsigned char mbEnabled, const CompBandParams *bands,
                     char forceRefresh, const double *freq, const double *gains,
                     char cpy, char applyCurve)
{
	if (rateIdx < 0 || rateIdx >= AURA_COMP_RATE_SETS)
		return -1;
	if (!comp_active_load(jdsp, rateIdx, 0))
		return -4;
	/* [PATCHED-AuraDSP P-109 2026-12-21] L-4：宏参数只做上下限夹紧、不拒
	 * NaN。导出 API 绕过引擎参数层（参数层已拒 NaN）时，NaN 的 < > 比较
	 * 全为假会原样穿透——scHpf=NaN 使检波 `<= 0` 判假，包络被 NaN 永久
	 * 粘住。宏参数 / 建表率 / 频段表任一非有限即拒绝提交（-1，与
	 * AURADSP_E_PARAM 同值），调用方按失败处理、不新启用压限器。 */
	if (!isfinite(tableFs) || !isfinite(thresholdDb) || !isfinite(ratio) ||
	    !isfinite(kneeDb) || !isfinite(mix) || !isfinite(attackT) ||
	    !isfinite(releaseT) || !isfinite(scHpfHz))
		return -1;
	if (cpy && freq && gains) {
		for (int i = 0; i < NUMPTS_DRS; ++i)
			if (!isfinite(freq[i]) || !isfinite(gains[i])) return -1;
	}
	const double deadline = comp_now_ms() + kCompSlotWaitMs;

	for (int ch = 0; ch < AURA_COMP_CHANNELS; ++ch)
	{
		FFTCompander *active = comp_active_load(jdsp, rateIdx, ch);
		if (!active)
			return -4;
		int slot = CompressorPickSlotWait(jdsp, deadline);
		if (slot < 0)
			return -4;
		CompSlot *dst = &jdsp->compSlots[slot];
		/* 变更判定以活动快照当前参数为基线（这三个字段控制侧写、RT 不碰，
		 * 读取稳定）；判定结果同时决定影子装载范围（Init 会重算全部表/簿记，
		 * 无需 1.19MB 全量拷贝）。 */
		const char initWillRun = (tfresolution != active->tfresolution ||
		                          granularity != active->granularity) || forceRefresh;
		if (CompressorCopyActive(dst, jdsp, active, deadline, initWillRun) != 1)
			return -4;
		FFTCompander *cm = &dst->cm;
		cm->attackT = attackT > 0.0f ? attackT : 0.001f;
		cm->releaseT = releaseT > 0.0f ? releaseT : 0.001f;
		cm->tfresolution = tfresolution;
		cm->granularity = granularity;
		/* 构建（只写影子槽，与 RT 零交集） */
		if (initWillRun)
		{
			if (FFTCompanderInit(cm, tableFs, tfresolution, 3, 1.0) != 0)
				return -4;
			CompressorApplyParamTail(cm, tableFs);
		}
		else
		{
			/* [PATCHED-AuraDSP P-112] attack/release 只更新系数，保留 FIFO/OLA/输入环。 */
			CompressorApplyTimeFacs(cm, tableFs);
		}
		if (cpy && freq && gains)
		{
			memcpy(cm->freq2 + 1, freq, NUMPTS_DRS * sizeof(double));
			/* RV27-F-04：忽略外部逐段权重，统一按 -1.0 写入。 */
			for (int i = 0; i < NUMPTS_DRS; ++i)
				cm->gains2[i + 1] = -1.0;
		}
		if (applyCurve)
			CompressorApplyCurve(cm, tableFs);
		/* [PATCHED-AuraDSP P-122] freq2 定稿后重建段号表。 */
		comp_rebuild_sc_hpf_table(cm);
		/* [PATCHED-AuraDSP P-069] 八个影子槽接收同一组宏参数；不进入
		 * initWillRun，调阈值/比率不重建 OLA、检波器或滤波器状态。 */
		/* [PATCHED-AuraDSP P-121] 范围钳制与参数层对齐：ratio<1 直达
		 * 增益律 k=1-1/ratio 除零/反向放大，threshold 超域同钳。 */
		cm->thresholdDb = thresholdDb < -60.0f ? -60.0f : (thresholdDb > 0.0f ? 0.0f : thresholdDb);
		cm->ratio = ratio < 1.0f ? 1.0f : (ratio > 20.0f ? 20.0f : ratio);
		cm->kneeDb = kneeDb > 0.0f ? kneeDb : 0.0f;
		cm->mix = mix < 0.0f ? 0.0f : (mix > 1.0f ? 1.0f : mix);
		cm->scHpf = scHpfHz < 0.0f ? 0.0f : (scHpfHz > 1000.0f ? 1000.0f : scHpfHz);
		comp_rebuild_sc_hpf_table(cm);
		/* [PATCHED-AuraDSP P-097] 7 段独立参数与每段 attack/release 系数。 */
		cm->mbEnabled = mbEnabled;
		cm->bandAnySolo = 0;
		const float bandRate = (cm->tfresolution == 3) ? tableFs : cm->spectralRate;
		for (int b = 0; b < NUMPTS_DRS; ++b) {
			CompBandParams bp;
			if (bands) {
				bp = bands[b];
			} else {
				bp.thresholdDb = thresholdDb;
				bp.ratio = ratio;
				bp.kneeDb = kneeDb;
				bp.attackT = attackT;
				bp.releaseT = releaseT;
				bp.enable = 1;
				bp.solo = 0;
				bp.mute = 0;
			}
			/* [PATCHED-AuraDSP P-109] bands[] 未经引擎层校验：非有限字段回落
			 * 到同批宏参数（上面已保证有限）；NaN 的时间常数会让
			 * comp_time_fac 产出 NaN fac，包络永久粘住。 */
			if (!isfinite(bp.thresholdDb)) bp.thresholdDb = thresholdDb;
			if (!isfinite(bp.ratio)) bp.ratio = ratio;
			if (!isfinite(bp.kneeDb)) bp.kneeDb = kneeDb;
			if (!isfinite(bp.attackT)) bp.attackT = attackT;
			if (!isfinite(bp.releaseT)) bp.releaseT = releaseT;
			/* [PATCHED-AuraDSP P-121] 逐段同钳。 */
			if (bp.thresholdDb < -60.0f) bp.thresholdDb = -60.0f;
			if (bp.thresholdDb > 0.0f) bp.thresholdDb = 0.0f;
			if (bp.ratio < 1.0f) bp.ratio = 1.0f;
			if (bp.ratio > 20.0f) bp.ratio = 20.0f;
			bp.attackFac = comp_time_fac(bp.attackT, bandRate);
			bp.releaseFac = comp_time_fac(bp.releaseT, bandRate);
			/* [PATCHED-AuraDSP P-114] solo 只对 enabled 段有意义：disabled 段上残留 solo 不能
			 * 让其它段全部旁路。 */
			if (bp.solo && bp.enable) cm->bandAnySolo = 1;
			cm->bands[b] = bp;
		}
		cm->isMono = (ch > 0) ? 1 : 0;
		/* 逐声道原子换指针（P-085 acquire/release 发布；RT 块首只读一次，
		 * 数据依赖保证后续字段读取不会重排到指针读取之前）。后续声道失败
		 * 不回滚本声道发布，重试从当前活动快照继续。 */
		FFTCompander *prev = comp_active_load(jdsp, rateIdx, ch);
		comp_active_store(jdsp, rateIdx, ch, cm);
	aura_u64_store_relaxed(&dst->retiredAt, 0);
	const uint64_t q = aura_u64_load_relaxed(&jdsp->compProcCount); /* 换指针后读（与 B1-a/b 同序） */
		if (prev != cm)
	aura_u64_store_relaxed(&((CompSlot *)prev)->retiredAt, q + 1);
	aura_u64_store_relaxed(&jdsp->compSwapProc, q);
	}
	return 1;
}

/* [PATCHED-AuraDSP P-123] 同率别名：设备集活动指针指向工作集同声道槽。
 * 先发布两集再记退休：被换下的设备集旧槽若仍在工作集活动面（别名
 * 态下重复调用）不记退休；否则 retiredAt=procCount+1，PickSlot 扫描
 * 两集活动指针，别名槽在任一集活动即不可选作影子，退休证明成立。 */
void CompressorAliasDeviceSet(JamesDSPLib *jdsp)
{
#if AURA_COMP_DUAL_TABLE
	for (int ch = 0; ch < AURA_COMP_CHANNELS; ++ch)
	{
		FFTCompander *next = comp_active_load(jdsp, 0, ch);
		FFTCompander *prev = comp_active_load(jdsp, 1, ch);
		if (!next || prev == next)
			continue;
		comp_active_store(jdsp, 1, ch, next);
		int stillActive = 0;
		for (int r = 0; r < AURA_COMP_RATE_SETS && !stillActive; ++r)
		for (int k = 0; k < AURA_COMP_CHANNELS; ++k)
			if (prev == comp_active_load(jdsp, r, k)) { stillActive = 1; break; }
		if (!stillActive && prev)
			aura_u64_store_relaxed(&((CompSlot *)prev)->retiredAt,
			    aura_u64_load_relaxed(&jdsp->compProcCount) + 1);
	}
#else
	(void)jdsp;
#endif
}
/* [PATCHED-AuraDSP P-123] legacy 入口双提交：工作集 @fs + 设备集
 * @trueSampleRate（同率别名短路）。任一失败返回非 1，调用方保留
 * compForceRefresh 待 apply_comp 收敛，设备集不留陈旧参数。 */
static int comp_commit_both(JamesDSPLib *jdsp, int granularity,
                            int tfresolution, float thresholdDb, float ratio,
                            float kneeDb, float mix, float attackT,
                            float releaseT, float scHpfHz,
                            unsigned char mbEnabled,
                            const CompBandParams *bands, char forceRefresh,
                            const double *freq, const double *gains,
                            char cpy, char applyCurve)
{
	int rc = CompressorCommit(jdsp, 0, jdsp->fs, granularity, tfresolution,
	                          thresholdDb, ratio, kneeDb, mix, attackT,
	                          releaseT, scHpfHz, mbEnabled, bands,
	                          forceRefresh, freq, gains, cpy, applyCurve);
	if (rc != 1)
		return rc;
	jdsp->compTableFs[0] = jdsp->fs;
#if AURA_COMP_DUAL_TABLE
	if (jdsp->trueSampleRate > 0.0f && jdsp->trueSampleRate != jdsp->fs)
	{
		rc = CompressorCommit(jdsp, 1, jdsp->trueSampleRate, granularity,
		                      tfresolution, thresholdDb, ratio, kneeDb, mix,
		                      attackT, releaseT, scHpfHz, mbEnabled, bands,
		                      forceRefresh, freq, gains, cpy, applyCurve);
		if (rc == 1)
			jdsp->compTableFs[1] = jdsp->trueSampleRate;
	}
	else
	{
		CompressorAliasDeviceSet(jdsp);
		jdsp->compTableFs[1] = jdsp->fs;
	}
#endif
	return rc;
}

/* [PATCHED-AuraDSP P-034] 初始化槽位与活动通道指针（P-123 双表 17 槽） */
void CompressorConstructor(JamesDSPLib *jdsp)
{
	double defaultFreq[NUMPTS_DRS] = { 95.0, 200.0, 400.0, 800.0, 1600.0, 3400.0, 7500.0 };
	for (int i = 0; i < AURA_COMP_SLOTS; ++i)
	{
		CompSlot *s = &jdsp->compSlots[i];
		FFTCompander *cm = &s->cm;
	aura_u64_store_relaxed(&s->retiredAt, 0);
		initIerper(&cm->pch, NUMPTS_DRS + 2);
		memcpy(cm->freq2 + 1, defaultFreq, NUMPTS_DRS * sizeof(double));
		cm->freq2[0] = 0.0;
		memset(cm->gains2, 0, sizeof(cm->gains2));
		cm->gains2[0] = cm->gains2[1];
		/* [PATCHED-AuraDSP P-069] 未提交宿主参数时也保持有效压缩比，避免除零。 */
		cm->thresholdDb = -18.0f;
		cm->ratio = 4.0f;
		cm->kneeDb = 0.0f;
		cm->mix = 1.0f;
		cm->attackT = 0.14f;
		cm->releaseT = 0.14f;
		cm->scHpf = 0.0f;
		cm->attack_fac = 0.0f;
		cm->release_fac = 0.0f;
		cm->freq2[NUMPTS_DRS + 1] = 24000.0;
		cm->isMono = ((i % AURA_COMP_CHANNELS) > 0) ? 1 : 0;
	}
	for (int r = 0; r < AURA_COMP_RATE_SETS; ++r)
	for (int i = 0; i < AURA_COMP_CHANNELS; ++i)
	{
		comp_active_store(jdsp, r, i,
		                  &jdsp->compSlots[r * AURA_COMP_CHANNELS + i].cm);
		comp_active_load(jdsp, r, i)->isMono = (i > 0) ? 1 : 0;
	}
	aura_u64_store_relaxed(&jdsp->compProcCount, 0);
	aura_u64_store_relaxed(&jdsp->compSwapProc, 0);
	jdsp->compTableFs[0] = 0.0f; jdsp->compTableFs[1] = 0.0f; /* [P-070/P-123] 尚未提交 */
	jdsp->compInFlight = 0;
	jdsp->comp_gr = 0.0f; for (int grb = 0; grb < NUMPTS_DRS; ++grb) jdsp->comp_gr_band[grb] = 0.0f;
}

void CompressorDestructor(JamesDSPLib *jdsp)
{
	for (int i = 0; i < AURA_COMP_SLOTS; ++i)
		freeIerper(&jdsp->compSlots[i].cm.pch);
	for (int r = 0; r < AURA_COMP_RATE_SETS; ++r)
	for (int i = 0; i < AURA_COMP_CHANNELS; ++i)
		comp_active_store(jdsp, r, i, 0);
}

void CompressorEnable(JamesDSPLib *jdsp, char enable)
{
	const char wasEnabled = jdsp->compEnabled;
	if (jdsp->compForceRefresh)
	{
		/* B1-c：刷新走影子提交（替代持锁原地全量重置）。以活动快照当前参数
		 * 为基线，forceRefresh=1 恒触发 Init。失败（-4，RT 卡在 comp 内
		 * >500ms 的极端场景）不清标志——已发布声道继续使用新快照，
		 * 未发布声道保持旧快照，下次 Enable / apply_comp 补上，绝不静默
		 * 丢掉刷新语义。此前停用时，失败的刷新不得因本次 Enable 请求
		 * 而新启用半初始化状态；已启用则保持运行并等待重试。 */
		FFTCompander *a = comp_active_load(jdsp, 0, 0);
		if (a && comp_commit_both(jdsp, a->granularity,
		                          a->tfresolution, a->thresholdDb, a->ratio, a->kneeDb, a->mix,
		                          a->attackT, a->releaseT, a->scHpf, a->mbEnabled, a->bands,
		                          1, 0, 0, 0, 1) == 1)
			jdsp->compForceRefresh = 0;
		else if (enable && !wasEnabled)
			return;
	}
	if (enable)
		jdsp->compEnabled = 1;
}

void CompressorDisable(JamesDSPLib *jdsp)
{
	/* [PATCHED-AuraDSP P-108 2026-12-21] RV18-ENG-29：不再从控制线程直写
	 * comp_gr / comp_gr_band——它们是 RT 逐块改写的计量（ProcessBlockStart
	 * 清零、处理中取 max），控制侧写入是数据竞争（后果限于 GR 读数混合）。
	 * 关闭后的 GR 归零由两处既有口径承担：引擎遥测只在压限器开启时发布
	 * （engine_chain.cpp 的 compOn ? … : 0），重开时 RT 块首先清零。 */
	jdsp->compEnabled = 0;
}

void CompressorSetParam(JamesDSPLib *jdsp, float fgt_facT, int granularity, int tfresolution, char forceRefresh)
{
	/* B1-c：影子构建 + 原子换指针（替代持 jdsp_lock 原地重置）。
	 * applyCurve=1：携带集不含 DREmult/headRoomdB（曲线字段），若本次 Init
	 * 改了 procUpTo 而曲线不重算，换入后 RT 将按陈旧曲线运行——原实现靠
	 * SetParam+SetGain 同一把锁内连续执行掩盖了该窗口，影子方案下必须让
	 * 每次提交自洽（用携带的 freq2/gains2 重算，与 SetGain(cpy=0) 同式）。 */
	/* [PATCHED-AuraDSP P-069] legacy 结构参数入口沿用活动快照的阈值/比率。 */
	FFTCompander *a = comp_active_load(jdsp, 0, 0);
	if (!a)
		return;
	if (comp_commit_both(jdsp, granularity, tfresolution,
	                 a->thresholdDb, a->ratio, a->kneeDb, a->mix,
	                 fgt_facT, fgt_facT, a->scHpf, a->mbEnabled, a->bands,
	                 forceRefresh, 0, 0, 0, 1) != 1)
		jdsp->compForceRefresh = 1;
}

void CompressorSetGain(JamesDSPLib *jdsp, double *freq, double *gains, char cpy)
{
	/* B1-c：同上。以活动快照当前参数为基线（参数未变不触发 Init），
	 * 只重算增益曲线（applyCurve=1）。 */
	FFTCompander *a = comp_active_load(jdsp, 0, 0);
	if (!a)
		return;
	if (comp_commit_both(jdsp, a->granularity, a->tfresolution,
	                 a->thresholdDb, a->ratio, a->kneeDb, a->mix,
	                 a->attackT, a->releaseT, a->scHpf, a->mbEnabled, a->bands,
	                 0, freq, gains, cpy, 1) != 1)
		jdsp->compForceRefresh = 1;
}

/* [PATCHED-AuraDSP P-034] 块处理生命周期与多声道逐通道处理
 * [PATCHED-AuraDSP P-117] RV22-ENG-10：inFlight 必须先于 compProcCount
 * 递增。CompressorCopyActive 的 seqlock 以「inFlight==0 → 读 pc1 →
 * 拷贝 → pc2==pc1 且 inFlight==0」验收；旧序（pc 先增）下，控制侧
 * 可在 RT 两次递增之间读到 inFlight==0、pc1 已是新值，整块在拷贝
 * 期间跑完后 pc 不再变、inFlight 回 0，撕裂拷贝被误验收。新序下
 * 块只要已开始 inFlight 必非零（拷贝前检查即拦），或 pc 必在窗内
 * 变化（复核拦），两路必居其一。RT 侧只是对调两个既有原子操作，
 * 零新增成本、不引入锁。 */
void CompressorProcessBlockStart(JamesDSPLib *jdsp)
{
	comp_inflight_inc(&jdsp->compInFlight);
	aura_u64_increment(&jdsp->compProcCount);
	jdsp->comp_gr = 0.0f; for (int grb = 0; grb < NUMPTS_DRS; ++grb) jdsp->comp_gr_band[grb] = 0.0f;
}

void CompressorProcessBlockEnd(JamesDSPLib *jdsp)
{
	comp_inflight_dec(&jdsp->compInFlight);
}

/* [PATCHED-AuraDSP P-066] 立体声缓冲区内核，供原生立体声与 MC 声道对共用。 */
static void CompressorProcessGammatoneStereo(FFTCompander *cm,
                                              const float *inLeft, const float *inRight,
                                              float *outLeft, float *outRight,
                                              unsigned int n)
{
	unsigned int smp, i, sb;
	float yre, yim;
	float *ZreL = cm->Zre;
	float *ZimL = cm->Zim;
	float *ZreR = ZreL + DYN_BANDS_GAMMATONE;
	float *ZimR = ZimL + DYN_BANDS_GAMMATONE;
	for (smp = 0; smp < n; smp++)
	{
		for (sb = 0; sb < DYN_BANDS_GAMMATONE; sb++)
		{
			filter2(&ZreL[sb], &ZimL[sb], &cm->bRe[sb], &cm->aRe[sb], &cm->aIm[sb], inLeft[smp], &yre, &yim);
			float leftMag = hypotf(yre, yim);
			filter2(&ZreR[sb], &ZimR[sb], &cm->bRe[sb], &cm->aRe[sb], &cm->aIm[sb], inRight[smp], &yre, &yim);
			float rightMag = hypotf(yre, yim);
			float magNormalized = mag2db((leftMag + rightMag) * 0.5f);
		cm->oldBuf[sb] = comp_env_step_for(cm, sb, cm->oldBuf[sb], magNormalized);
			cm->interpolatedGain[sb + 1] = processfftCompdB(cm, sb, comp_detector_db(cm, sb, cm->oldBuf[sb]));
		}
		cm->interpolatedGain[0] = cm->interpolatedGain[1];
		cm->interpolatedGain[DYN_BANDS_GAMMATONE + 1] = cm->interpolatedGain[DYN_BANDS_GAMMATONE];
		float *gn = cm->interpolatedGain + 1;
		cm->diffGain[0] = gn[0] + cm->dsSm * (cm->diffGain[0] - gn[0]);
		for (sb = 0; sb < DYN_BANDS_GAMMATONE - 1; sb++)
		{
			float diff = gn[sb + 1] - gn[sb];
			cm->diffGain[sb + 1] = diff + cm->dsSm * (cm->diffGain[sb + 1] - diff);
		}
		cm->updateIdx = (cm->updateIdx + 1) & (cm->updatePerNSmps - 1);
		if (cm->updateIdx == 0)
		{
			float c1, c2, d0, d1, unityGain;
			HSHOSVF2nd(cm->diffGain[0 + 1], cm->diffGain[0], &c1, &c2, &d0, &d1, &unityGain, cm->trigo);
			cm->d0step[0] = (d0 - cm->d0[0]) * cm->alpha;
			cm->d1step[0] = (d1 - cm->d1[0]) * cm->alpha;
			cm->c1step[0] = (c1 - cm->c1[0]) * cm->alpha;
			cm->c2step[0] = (c2 - cm->c2[0]) * cm->alpha;
			cm->overallGainstep = (unityGain - cm->overallGain) * cm->alpha;
			for (sb = 1; sb < DYN_BANDS_GAMMATONE - 1; sb++)
			{
				HSHOSVF2ndNoOverallGain(cm->diffGain[sb + 1], &c1, &c2, &d0, &d1, cm->trigo + sb * 4);
				cm->d0step[sb] = (d0 - cm->d0[sb]) * cm->alpha;
				cm->d1step[sb] = (d1 - cm->d1[sb]) * cm->alpha;
				cm->c1step[sb] = (c1 - cm->c1[sb]) * cm->alpha;
				cm->c2step[sb] = (c2 - cm->c2[sb]) * cm->alpha;
			}
		}
		for (sb = 0; sb < DYN_BANDS_GAMMATONE - 1; sb++)
		{
			cm->d0[sb] += cm->d0step[sb];
			cm->d1[sb] += cm->d1step[sb];
			cm->c1[sb] += cm->c1step[sb];
			cm->c2[sb] += cm->c2step[sb];
		}
		cm->overallGain += cm->overallGainstep;
		float x1 = inLeft[smp];
		float x2 = inRight[smp];
		for (i = 0; i < DYN_BANDS_GAMMATONE - 1; i++)
		{
			float y1 = x1 - cm->z1_AL[i] - cm->z2_AL[i];
			x1 = cm->d0[i] * y1 + cm->d1[i] * cm->z1_AL[i] + cm->z2_AL[i];
			cm->z2_AL[i] = cm->z2_AL[i] + cm->c2[i] * cm->z1_AL[i];
			cm->z1_AL[i] = cm->z1_AL[i] + cm->c1[i] * y1;
			float y2 = x2 - cm->z1_AR[i] - cm->z2_AR[i];
			x2 = cm->d0[i] * y2 + cm->d1[i] * cm->z1_AR[i] + cm->z2_AR[i];
			cm->z2_AR[i] = cm->z2_AR[i] + cm->c2[i] * cm->z1_AR[i];
			cm->z1_AR[i] = cm->z1_AR[i] + cm->c1[i] * y2;
		}
		outLeft[smp] = x1 * cm->overallGain;
		outRight[smp] = x2 * cm->overallGain;
	}
}

/* [PATCHED-AuraDSP P-103] 分频 7 段真实 GR：按频带取最大压缩量，经预留槽 22/23/30/31 发布。 */
static float CompressorMeasureGr(const FFTCompander *cm, float *bandGr)
{
	float maxBand[NUMPTS_DRS];
	for (int b = 0; b < NUMPTS_DRS; ++b) maxBand[b] = 0.0f;
	if (cm->tfresolution < 3)
	{
		unsigned int count = cm->smallGridSize > 0 ? cm->smallGridSize : (cm->procUpTo > 0 ? cm->procUpTo : 1);
		if (count > HALFWNDLEN_DRS) count = HALFWNDLEN_DRS;
		for (unsigned int i = 0; i < count; ++i)
		{
			const float g = cm->finalGain[i];
			if (g > 1e-6f && g < 0.999f)
			{
				const int b = CompressorBandIndex(cm, i);
				const float db = -20.0f * log10f(g);
				if (db > maxBand[b]) maxBand[b] = db;
			}
		}
	}
	else
	{
		/* [PATCHED-AuraDSP P-116] interpolatedGain 存的是 dB，
		 * 不能再乘 overallGain（线性）后当幅度比较：
		 * 压缩的负 dB 会被 g>0 过滤成 0，扩展的正 dB 会伪装成压缩。
		 * overallGain 是滤波器组输出缩放，不属于压缩增益，故不计入 GR。 */
		for (int sb = 0; sb < DYN_BANDS_GAMMATONE; sb++)
		{
			const float gainDb = cm->interpolatedGain[sb + 1];
			if (fabsf(gainDb) < 1e6f && gainDb < -0.001f)
			{
				const int b = CompressorBandIndex(cm, sb);
				const float db = -gainDb;
				if (db > maxBand[b]) maxBand[b] = db;
			}
		}
	}
	float maxGr = 0.0f;
	for (int b = 0; b < NUMPTS_DRS; ++b)
	{
		const float db = maxBand[b];
		if (bandGr) bandGr[b] = db;
		if (db > maxGr) maxGr = db;
	}
	return maxGr;
}

void CompressorProcess(JamesDSPLib *jdsp, size_t n, int enabled)
{
	/* B1-c：在途守卫双计数——RT 单写者，每块必过（stage_comp 恒在链中），
	 * 与 enabled 无关：停用期间块边界也要放行影子槽复用。
	 * compProcCount 供 retiredAt 边界判定；compInFlight 证明无调用持有
	 * 快照（入口 +1 / 出口 -1，lock 前缀全屏障）。
	 * [B4] enabled 由调用方传入（stage_comp 依据调用级门控或全局
	 * compEnabled 求值）——RT 不再为了「本次调用停用」而改写全局开关。 */
	CompressorProcessBlockStart(jdsp);
	if (enabled)
	{
		/* 块首一次读取活动快照；控制侧换指针不影响本块后续样本 */
		FFTCompander *cm = comp_active_load(jdsp, 0, 0); /* 工作率集 */
		if (cm)
		{
			cm->isMono = 0;
			if (cm->tfresolution < 3)
			{
				/* 整块交给 ProcessSamples：它内部按 hop 分块（填充→缺额→抽干），
				 * 并且**必须看到完整块长**才能算出正确的启动缺额（相位由块长与 hop
				 * 的最大公约数决定）。 */
				FFTCompanderProcessSamples(cm, jdsp->tmpBuffer[0], jdsp->tmpBuffer[1], (unsigned int)n,
				                           jdsp->tmpBuffer[0], jdsp->tmpBuffer[1]);
			}
			else
			{
				CompressorProcessGammatoneStereo(cm, jdsp->tmpBuffer[0], jdsp->tmpBuffer[1],
				                                      jdsp->tmpBuffer[0], jdsp->tmpBuffer[1],
				                                      (unsigned int)n);
			}
			/* [PATCHED-AuraDSP P-025 P2.4] 动态压缩增益衰减实时计量 */
			float grBand[NUMPTS_DRS];
			jdsp->comp_gr = CompressorMeasureGr(cm, grBand);
			for (int b = 0; b < NUMPTS_DRS; ++b)
				if (grBand[b] > jdsp->comp_gr_band[b]) jdsp->comp_gr_band[b] = grBand[b];
		}
	}
	CompressorProcessBlockEnd(jdsp);
}

/* [PATCHED-AuraDSP P-034] 单声道逐通道独立压缩处理 */
void CompressorProcessChannel(JamesDSPLib *jdsp, int rateIdx, int ch, const float *in, float *out, size_t n, int enabled)
{
	if (!jdsp || ch < 0 || ch >= AURA_COMP_CHANNELS || !in || !out || n == 0)
		return;
	if (!enabled)
	{
		if (in != out)
			memcpy(out, in, n * sizeof(float));
		return;
	}
	FFTCompander *cm = comp_active_load(jdsp, rateIdx, ch);
	if (!cm)
	{
		if (in != out)
			memcpy(out, in, n * sizeof(float));
		return;
	}
	cm->isMono = 1;
	if (cm->tfresolution < 3)
	{
		FFTCompanderProcessSamplesMono(cm, in, (unsigned int)n, out);
	}
	else
	{
		unsigned int smp, i, sb;
		float yre, yim;
		float *ZreL = cm->Zre;
		float *ZimL = cm->Zim;
		for (smp = 0; smp < n; smp++)
		{
			for (sb = 0; sb < DYN_BANDS_GAMMATONE; sb++)
			{
				filter2(&ZreL[sb], &ZimL[sb], &cm->bRe[sb], &cm->aRe[sb], &cm->aIm[sb], in[smp], &yre, &yim);
				float leftMag = hypotf(yre, yim);
				float magNormalized = mag2db(leftMag);
		cm->oldBuf[sb] = comp_env_step_for(cm, sb, cm->oldBuf[sb], magNormalized);
				cm->interpolatedGain[sb + 1] = processfftCompdB(cm, sb, comp_detector_db(cm, sb, cm->oldBuf[sb]));
			}
			cm->interpolatedGain[0] = cm->interpolatedGain[1];
			cm->interpolatedGain[DYN_BANDS_GAMMATONE + 1] = cm->interpolatedGain[DYN_BANDS_GAMMATONE];
			float *gn = cm->interpolatedGain + 1;
			cm->diffGain[0] = gn[0] + cm->dsSm * (cm->diffGain[0] - gn[0]);
			for (sb = 0; sb < DYN_BANDS_GAMMATONE - 1; sb++)
			{
				float diff = gn[sb + 1] - gn[sb];
				cm->diffGain[sb + 1] = diff + cm->dsSm * (cm->diffGain[sb + 1] - diff);
			}
			cm->updateIdx = (cm->updateIdx + 1) & (cm->updatePerNSmps - 1);
			if (cm->updateIdx == 0)
			{
				float c1, c2, d0, d1, unityGain;
				HSHOSVF2nd(cm->diffGain[0 + 1], cm->diffGain[0], &c1, &c2, &d0, &d1, &unityGain, cm->trigo);
				cm->d0step[0] = (d0 - cm->d0[0]) * cm->alpha;
				cm->d1step[0] = (d1 - cm->d1[0]) * cm->alpha;
				cm->c1step[0] = (c1 - cm->c1[0]) * cm->alpha;
				cm->c2step[0] = (c2 - cm->c2[0]) * cm->alpha;
				cm->overallGainstep = (unityGain - cm->overallGain) * cm->alpha;
				for (sb = 1; sb < DYN_BANDS_GAMMATONE - 1; sb++)
				{
					HSHOSVF2ndNoOverallGain(cm->diffGain[sb + 1], &c1, &c2, &d0, &d1, cm->trigo + sb * 4);
					cm->d0step[sb] = (d0 - cm->d0[sb]) * cm->alpha;
					cm->d1step[sb] = (d1 - cm->d1[sb]) * cm->alpha;
					cm->c1step[sb] = (c1 - cm->c1[sb]) * cm->alpha;
					cm->c2step[sb] = (c2 - cm->c2[sb]) * cm->alpha;
				}
			}
			for (sb = 0; sb < DYN_BANDS_GAMMATONE - 1; sb++)
			{
				cm->d0[sb] += cm->d0step[sb];
				cm->d1[sb] += cm->d1step[sb];
				cm->c1[sb] += cm->c1step[sb];
				cm->c2[sb] += cm->c2step[sb];
			}
			cm->overallGain += cm->overallGainstep;
			float x1 = in[smp];
			for (i = 0; i < DYN_BANDS_GAMMATONE - 1; i++)
			{
				float y1 = x1 - cm->z1_AL[i] - cm->z2_AL[i];
				x1 = cm->d0[i] * y1 + cm->d1[i] * cm->z1_AL[i] + cm->z2_AL[i];
				cm->z2_AL[i] = cm->z2_AL[i] + cm->c2[i] * cm->z1_AL[i];
				cm->z1_AL[i] = cm->z1_AL[i] + cm->c1[i] * y1;
			}
			out[smp] = x1 * cm->overallGain;
		}
	}
	float grBand[NUMPTS_DRS];
	float gr_db = CompressorMeasureGr(cm, grBand);
	if (gr_db > jdsp->comp_gr) jdsp->comp_gr = gr_db;
	for (int b = 0; b < NUMPTS_DRS; ++b)
		if (grBand[b] > jdsp->comp_gr_band[b]) jdsp->comp_gr_band[b] = grBand[b];
}

/* [PATCHED-AuraDSP P-066] MC 声道对共享检测器，沿用原生立体声处理内核。 */
void CompressorProcessChannelPair(JamesDSPLib *jdsp, int rateIdx, int ch0, int ch1,
                                  const float *in0, const float *in1,
                                  float *out0, float *out1, size_t n, int enabled)
{
	if (!jdsp || ch0 < 0 || ch1 != ch0 + 1 || ch1 >= AURA_COMP_CHANNELS ||
		!in0 || !in1 || !out0 || !out1 || n == 0)
		return;
	if (!enabled)
	{
		if (out0 != in0) memcpy(out0, in0, n * sizeof(float));
		if (out1 != in1) memcpy(out1, in1, n * sizeof(float));
		return;
	}
	FFTCompander *cm = comp_active_load(jdsp, rateIdx, ch0);
	if (!cm)
	{
		if (out0 != in0) memcpy(out0, in0, n * sizeof(float));
		if (out1 != in1) memcpy(out1, in1, n * sizeof(float));
		return;
	}
	cm->isMono = 0;
	if (cm->tfresolution < 3)
		FFTCompanderProcessSamples(cm, in0, in1, (unsigned int)n, out0, out1);
	else
		CompressorProcessGammatoneStereo(cm, in0, in1, out0, out1, (unsigned int)n);
	float grBand[NUMPTS_DRS];
	float gr_db = CompressorMeasureGr(cm, grBand);
	if (gr_db > jdsp->comp_gr) jdsp->comp_gr = gr_db;
	for (int b = 0; b < NUMPTS_DRS; ++b)
		if (grBand[b] > jdsp->comp_gr_band[b]) jdsp->comp_gr_band[b] = grBand[b];
}
