void NSEEL_HOSTSTUB_EnterMutex() { }
void NSEEL_HOSTSTUB_LeaveMutex() { }
#include "../jdsp_header.h"
#include <math.h>
#include <time.h>
#ifdef _WIN32
#include <intrin.h>
#endif
/* [PATCHED-AuraDSP P-127] LiveProg 编译/安装分离与环境快照（APP1-20 修法二）：
 * LiveProgCompileInto/Prepare/Install 与 LiveProgSetChannels 只操作快照/目标槽。 */
/* [PATCHED-AuraDSP P-016 B1] 影子 VM 编译（替代原「持 jdsp_lock 原地编译」）。
 *
 * 背景（全量审查 B1/P0）：原 LiveProgStringParser 持 jdsp_lock 调
 * LiveProgLoadCode→NSEEL_code_compile ×2，而 kAuraStages liveprog lock=1
 * 令 RT 的 stage_liveprog 每块都取同一把锁——EEL 编译按用户自述可达
 * ≥2s（liveprog_page.dart:650），RT 在 EnterCriticalSection 上无限期等待
 * （无超时/无优先级继承）⇒ 整段音频卡死，即「加载脚本时卡顿」的根因。
 *
 * 设计（P-006 mEQ 卷积器双缓冲同范式）：
 *   - JamesDSPLib 预分配 AURA_LIVEPROG_SLOTS(3) 个 LiveProg 槽（各含独立
 *     NSEEL VM），eel_active_load(jdsp) 指向当前活动快照；
 *   - 控制线程把 EEL 编译进「非活动」影子槽，成功后原子换 eel_active_load(jdsp) 指针
 *     （P-085 acquire/release 发布；RT 块首只读一次，块内不碰换出实例）；
 *   - 在途守卫（双条件，任一满足即可复用换下的槽）：
 *       a) eelInFlight == 0——无任何在途 LiveProgProcess 调用
 *          （RT 入口原子 +1/出口 -1；x86 TSO + lock 前缀全屏障下，
 *          控制侧换指针后读到的 0 严谨证明无调用持有旧快照）。
 *          覆盖音频停流（eelProcCount 冻结）时的连续加载；
 *       b) eelProcCount >= retiredAt——换下后至少跑满 1 个音频块，
 *          保证换出瞬间在途的那次 Process 已返回（retiredAt = 换下时
 *          快照 +1，RT 每块在 LiveProgProcess 入口递增 eelProcCount）。
 *   - 两条件皆不满足（RT 卡在长块内，如 JamesDSPSetSampleRate 重建期间）
 *     时控制侧有界等待（500ms 墙钟），仍无槽返回 -4（引擎忙，可重试），
 *     绝不退化到活动槽原地编译——那会与 RT 竞争（UAF）；
 *   - stage_liveprog 的 lock 标志随之置 0：RT 不再为 liveprog 取锁。
 */
#define kLiveProgSlots AURA_LIVEPROG_SLOTS
#define kLiveProgSlotWaitMs 500

/* [PATCHED-AuraDSP P-085] eel acquire/release publication. */
static LiveProg *eel_active_load(JamesDSPLib *jdsp)
{
	return (LiveProg*)aura_ptr_load_acquire((void**)&jdsp->eel);
}
static void eel_active_store(JamesDSPLib *jdsp, LiveProg *next)
{
	aura_ptr_store_release((void**)&jdsp->eel, next);
}

/* RT 在途计数（x86：lock 前缀即全屏障；POSIX：__sync 内建） */
static long lp_inflight_inc(volatile long *p)
{
#ifdef _WIN32
	return _InterlockedIncrement(p);
#else
	return __sync_add_and_fetch((long*)p, 1);
#endif
}
static long lp_inflight_dec(volatile long *p)
{
#ifdef _WIN32
	return _InterlockedDecrement(p);
#else
	return __sync_sub_and_fetch((long*)p, 1);
#endif
}
static long lp_inflight_load(volatile long *p)
{
#ifdef _WIN32
	/* cmpxchg 同值：带 lock 前缀的读，防编译器重排 + 全屏障 */
	return _InterlockedCompareExchange(p, 0, 0);
#else
	return __sync_val_compare_and_swap((long*)p, 0, 0);
#endif
}
static double lp_now_ms(void)
{
#ifdef _WIN32
	return (double)GetTickCount64();
#else
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1000000.0;
#endif
}
static void lp_sleep_ms(unsigned int ms)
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

static void LiveProgSlotInitVM(LiveProg *pg, float fs, float devFs, int numCh)
{
	pg->compileSucessfully = 0;
	pg->codehandleInit = 0;
	pg->codehandleSlider = 0;
	pg->codehandleProcess = 0;
	pg->retiredAt = 0;
	pg->vmFs = 0;
	pg->vmDevFs = 0;
	pg->vmNumCh = 0;
	pg->vmNch = 0;
	pg->input1 = 0;
	pg->input2 = 0;
	pg->snapFs = fs;
	pg->snapDevFs = (devFs > 0.0f) ? devFs : fs;
	pg->snapNumCh = (numCh > 0) ? numCh : 2;
	pg->vm = NSEEL_VM_alloc(); // create virtual machine
	if (!pg->vm)
		return; /* OOM：槽不可用，编译时自然跳过 */
	/* [PATCHED-AuraDSP P-053] 拒绝 sleep 等阻塞内建（编译期校验）。 */
	NSEEL_VM_SetFunctionValidator(pg->vm, NSEEL_aura_default_validator, NULL);
	pg->vmFs = NSEEL_VM_regvar(pg->vm, "srate");
	if (pg->vmFs)
		*pg->vmFs = fs;
	/* [PATCHED-AuraDSP P-038] 宿主环境感知变量绑定与初始值 */
	pg->vmDevFs = NSEEL_VM_regvar(pg->vm, "dev_srate");
	if (pg->vmDevFs)
		*pg->vmDevFs = pg->snapDevFs;
	pg->vmNumCh = NSEEL_VM_regvar(pg->vm, "num_ch");
	if (pg->vmNumCh)
		*pg->vmNumCh = (float)pg->snapNumCh;
	pg->vmNch = NSEEL_VM_regvar(pg->vm, "nch");
	if (pg->vmNch)
		*pg->vmNch = (float)pg->snapNumCh;
	pg->input1 = NSEEL_VM_regvar(pg->vm, "spl0");
	pg->input2 = NSEEL_VM_regvar(pg->vm, "spl1");
}
void LiveProgConstructor(JamesDSPLib *jdsp)
{
	const float devFs = (jdsp->trueSampleRate > 0.0f) ? jdsp->trueSampleRate : jdsp->fs;
	const int nch = (jdsp->numChannels > 0) ? jdsp->numChannels : 2;
	for (int i = 0; i < kLiveProgSlots; ++i)
		LiveProgSlotInitVM(&jdsp->eelSlots[i], jdsp->fs, devFs, nch);
	eel_active_store(jdsp, &jdsp->eelSlots[0]);
	jdsp->eelProcCount = 0;
	jdsp->eelSwapProc = 0;
	jdsp->eelInFlight = 0;
}
void LiveProgDestructor(JamesDSPLib *jdsp)
{
	for (int i = 0; i < kLiveProgSlots; ++i)
	{
		LiveProg *pg = &jdsp->eelSlots[i];
		if (pg->vm)
		{
			NSEEL_code_free(pg->codehandleInit);
			NSEEL_code_free(pg->codehandleSlider);
			NSEEL_code_free(pg->codehandleProcess);
			NSEEL_VM_free(pg->vm);
			pg->vm = 0;
			pg->codehandleInit = 0;
			pg->codehandleSlider = 0;
			pg->codehandleProcess = 0;
			pg->vmFs = 0;
			pg->vmDevFs = 0;
			pg->vmNumCh = 0;
			pg->vmNch = 0;
			pg->input1 = 0;
			pg->input2 = 0;
		}
	}
	eel_active_store(jdsp, 0);
}
void LiveProgEnable(JamesDSPLib *jdsp)
{
	LiveProg *eel = eel_active_load(jdsp);
	/* 单次对齐 float 写（x86 原子）；RT 最多少读一个新环境值 */
	if (eel)
	{
		const float devFs = (jdsp->trueSampleRate > 0.0f) ? jdsp->trueSampleRate : jdsp->fs;
		const float nch = (float)((jdsp->numChannels > 0) ? jdsp->numChannels : 2);
		if (eel->vmFs)
			*eel->vmFs = jdsp->fs;
		if (eel->vmDevFs)
			*eel->vmDevFs = devFs;
		if (eel->vmNumCh)
			*eel->vmNumCh = nch;
		if (eel->vmNch)
			*eel->vmNch = nch;
	}
	jdsp->liveprogEnabled = 1;
}
void LiveProgDisable(JamesDSPLib *jdsp)
{
	jdsp->liveprogEnabled = 0;
}
void LiveProgUnload(JamesDSPLib *jdsp)
{
	LiveProg *eel = eel_active_load(jdsp);
	/* 单次 int 写（x86 原子）；RT 最多少停用一块 */
	if (eel)
		eel->compileSucessfully = 0;
}
/* [PATCHED-AuraDSP P-038] 通道数切换时同步通知活动槽环境变量。
 * APP1-20 修法二（2026-12-25）：不再遍历写影子槽——编译在 ctrl_mutex 外
 * 进行时，影子槽环境由编译开始快照写入、安装前再用当前环境刷新，避免
 * 与 reset_channel_state 并发写同一影子槽。 */
void LiveProgSetChannels(JamesDSPLib *jdsp, int channels)
{
	if (!jdsp || channels <= 0) return;
	jdsp->numChannels = channels;
	LiveProg *eel = eel_active_load(jdsp);
	if (eel)
	{
		eel->snapNumCh = channels;
		if (eel->vmNumCh)
			*eel->vmNumCh = (float)channels;
		if (eel->vmNch)
			*eel->vmNch = (float)channels;
	}
}
/* [PATCHED-AuraDSP P-081 2026-12-10] 段体是否含有效代码：空段（或仅空白/
 * 换行）不再送进 EEL 编译器，而是按 no-op "0;" 处理。修复仅 @init 的
 * 演算/打印脚本（assets/liveprog/utility/hpfloat.eel）与空 @init 的
 * 纯 @sample 脚本被 "Syntax error at ... section" 误拒的问题。 */
static int lp_sec_has_code(const char *s)
{
	if (!s)
		return 0;
	while (*s)
	{
		if (*s != ' ' && *s != '\t' && *s != '\r' && *s != '\n')
			return 1;
		s++;
	}
	return 0;
}
/* 在指定槽上完整编译（freevars→init_memRegion→regvar→compile×2→exec init）。
 * 只动 pg（影子槽），不碰 eel_active_load(jdsp)；失败时清掉本槽残留 code handle，
 * 保证该槽可再次被选为编译目标。返回 1=成功，<0=失败（错误码口径不变）。 */
static int LiveProgCompileInto(LiveProg *pg, float fs, float devFs, int numCh,
                               const float *sliderInit,
                               char *codeTextInit, char *codeTextSlider, char *codeTextProcess)
{
	if (!pg->vm)
		return -1;
	pg->compileSucessfully = 0;
	compileContext *ctx = (compileContext*)pg->vm;
	NSEEL_VM_freevars(pg->vm);
	NSEEL_init_memRegion(pg->vm);
	/* [PATCHED-AuraDSP P-045 2026-10-31] gmem 每次编译前清零（旧内嵌数组的 memset 语义）。
	 * 不再 memset 整个 64MB：只清已提交前缀——惰性分配器保证未提交页本来就是
	 * 全零，语义等价，同时避免「一编译就提交满 64MB」。 */
	if (ctx->ram_state)
		aura_eel_ram_clear(ctx->ram_state);
	pg->vmFs = NSEEL_VM_regvar(pg->vm, "srate");
	if (pg->vmFs)
		*pg->vmFs = fs;
	/* [PATCHED-AuraDSP P-038] 宿主环境感知变量与快照。
	 * APP1-20 修法二：环境由调用方在 ctrl_mutex 内快照后传入，编译在锁外
	 * 进行，不再读 jdsp 的可变字段。 */
	const float dev = (devFs > 0.0f) ? devFs : fs;
	const int nch = (numCh > 0) ? numCh : 2;
	pg->vmDevFs = NSEEL_VM_regvar(pg->vm, "dev_srate");
	if (pg->vmDevFs)
		*pg->vmDevFs = dev;
	pg->vmNumCh = NSEEL_VM_regvar(pg->vm, "num_ch");
	if (pg->vmNumCh)
		*pg->vmNumCh = (float)nch;
	pg->vmNch = NSEEL_VM_regvar(pg->vm, "nch");
	if (pg->vmNch)
		*pg->vmNch = (float)nch;
	pg->snapFs = fs;
	pg->snapDevFs = dev;
	pg->snapNumCh = nch;
	pg->input1 = NSEEL_VM_regvar(pg->vm, "spl0");
	pg->input2 = NSEEL_VM_regvar(pg->vm, "spl1");
	/* [PATCHED-AuraDSP P-001 2026-10-09] 宿主滑块：编译前注册 slider1..64，
	 * 供 engine_api "liveprog.paramN" 写值（freevars 会清掉旧注册，
	 * 因此必须在每次编译内紧跟 init_memRegion 重注册）。
	 * 补丁说明见 engine/legacy/PATCHES.md [PATCHED-AuraDSP P-014 2026-10-16]。
	 * APP1-20 修法二：初值来自调用方快照，不再在锁外读活动 VM 寄存器。 */
	for (int aura_i = 1; aura_i <= 64; aura_i++)
	{
		char aura_nm[16];
		snprintf(aura_nm, sizeof(aura_nm), "slider%d", aura_i);
		float *aura_v = NSEEL_VM_regvar(pg->vm, aura_nm);
		float init_v = sliderInit ? sliderInit[aura_i - 1] : 0.0f;
		if (aura_v) *aura_v = init_v;
	}
	if (pg->codehandleInit)
	{
		NSEEL_code_free(pg->codehandleInit);
		pg->codehandleInit = 0;
	}
	if (pg->codehandleSlider)
	{
		NSEEL_code_free(pg->codehandleSlider);
		pg->codehandleSlider = 0;
	}
	if (pg->codehandleProcess)
	{
		NSEEL_code_free(pg->codehandleProcess);
		pg->codehandleProcess = 0;
	}
	ctx->functions_common = 0;
	pg->codehandleInit = NSEEL_code_compile_ex(pg->vm,
		lp_sec_has_code(codeTextInit) ? codeTextInit : "0;", 0, 1);
	if (!pg->codehandleInit)
	{
		pg->compileSucessfully = 0;
		return -1;
	}
	NSEEL_aura_budget_arm(pg->codehandleInit, 4000000); /* [PATCHED-AuraDSP P-053] */
	NSEEL_code_execute(pg->codehandleInit);

	if (lp_sec_has_code(codeTextSlider))
	{
		pg->codehandleSlider = NSEEL_code_compile(pg->vm, codeTextSlider, 0);
		if (!pg->codehandleSlider)
		{
			pg->compileSucessfully = 0;
			if (pg->codehandleInit)
			{
				NSEEL_code_free(pg->codehandleInit);
				pg->codehandleInit = 0;
			}
			return -5;
		}
		/* [PATCHED-AuraDSP P-059] 编译路径会额外初跑一次 @slider；
		 * 该次也遵守 @init-only 契约，@init 本身仍在 guard 外。 */
		aura_eel_rt_guard_enter();
		NSEEL_code_execute(pg->codehandleSlider);
		aura_eel_rt_guard_leave();
	}

	pg->codehandleProcess = NSEEL_code_compile(pg->vm,
		lp_sec_has_code(codeTextProcess) ? codeTextProcess : "0;", 0);
	if (!pg->codehandleProcess)
	{
		pg->compileSucessfully = 0;
		if (pg->codehandleInit)
		{
			NSEEL_code_free(pg->codehandleInit);
			pg->codehandleInit = 0;
		}
		if (pg->codehandleSlider)
		{
			NSEEL_code_free(pg->codehandleSlider);
			pg->codehandleSlider = 0;
		}
		return -3;
	}
	pg->compileSucessfully = 1;
	return 1;
}
/* 选编译目标槽：非活动 + VM 可用 + 在途守卫通过（双条件任一满足）：
 *   a) eelInFlight == 0（无在途调用，覆盖音频停流）；
 *   b) eelProcCount >= retiredAt（换下后跑满 1 块）。
 * 返回 0 表示暂无可用槽（RT 卡在长块内的极端场景）。 */
static LiveProg *LiveProgPickSlot(JamesDSPLib *jdsp)
{
	const long inFlight = lp_inflight_load(&jdsp->eelInFlight);
	for (int i = 0; i < kLiveProgSlots; ++i)
	{
		LiveProg *s = &jdsp->eelSlots[i];
		if (s == eel_active_load(jdsp) || !s->vm)
			continue;
		if (inFlight != 0 && jdsp->eelProcCount < s->retiredAt)
			continue;
		return s;
	}
	return 0;
}
/* APP1-20 修法二（2026-12-25）：编译/安装分离。
 * 旧调用方（LiveProgStringParser / 探针 / legacy jamesdsp.c）仍走
 * LiveProgCompileAndSwap：快照环境与活动滑块后立即编译并换入。
 * 引擎 API 路径在 ctrl_mutex 外调 LiveProgCompilePrepare，再在 ctrl_mutex
 * 内调 LiveProgInstall，避免编译期间阻塞其它控制调用。
 * L14（owner 2026-12-25 裁定 A）：引擎 API 立体声路径的滑块初值取宿主
 * h->p.lp_param 镜像，不读活动 VM 寄存器；脚本自改 slider 不跨重编译保留。 */
static void LiveProgSnapshotActiveSliders(JamesDSPLib *jdsp, float *out)
{
	for (int i = 0; i < 64; ++i)
		out[i] = 0.0f;
	LiveProg *active = eel_active_load(jdsp);
	if (!active || !active->vm)
		return;
	for (int i = 0; i < 64; ++i)
	{
		char nm[16];
		snprintf(nm, sizeof(nm), "slider%d", i + 1);
		float *v = NSEEL_VM_regvar(active->vm, nm);
		if (v)
			out[i] = *v;
	}
}

/* 选影子槽并编译（不换指针）。返回 1=成功并写 *out_slot；<0=失败。
 * 调用方须保证同一 jdsp 同时只有一个编译在途（引擎侧由 lp_compile_mutex
 * 串行化）。 */
static int LiveProgCompilePrepared(JamesDSPLib *jdsp,
                                   char *codeTextInit, char *codeTextSlider,
                                   char *codeTextProcess,
                                   float fs, float devFs, int numCh,
                                   const float *sliderInit,
                                   LiveProg **out_slot)
{
	if (out_slot)
		*out_slot = 0;
	LiveProg *target = LiveProgPickSlot(jdsp);
	if (!target)
	{
		/* 有界等待（墙钟上界；Sleep(1) 实际粒度可达 ~15ms，故按时间收敛）：
		 * RT 一旦恢复流动，块边界或在途归零即放行一个槽。
		 * 绝不退化到活动槽原地编译——那会与 RT 竞争（UAF）。 */
		const double deadline = lp_now_ms() + kLiveProgSlotWaitMs;
		for (;;)
		{
			lp_sleep_ms(1);
			target = LiveProgPickSlot(jdsp);
			if (target)
				break;
			if (lp_now_ms() >= deadline)
				return -4;
		}
	}
	int rc = LiveProgCompileInto(target, fs, devFs, numCh, sliderInit,
	                             codeTextInit, codeTextSlider, codeTextProcess);
	if (rc != 1)
		return rc;
	if (out_slot)
		*out_slot = target;
	return 1;
}

/* 安装已编译的影子槽：先把当前环境写入目标槽（此时尚未发布给 RT），
 * 再原子换指针并设置 retiredAt。调用方须持有 ctrl_mutex。 */
void LiveProgInstall(JamesDSPLib *jdsp, LiveProg *slot,
                     float fs, float devFs, int numCh)
{
	if (!jdsp || !slot)
		return;
	const float dev = (devFs > 0.0f) ? devFs : fs;
	const int nch = (numCh > 0) ? numCh : 2;
	slot->snapFs = fs;
	slot->snapDevFs = dev;
	slot->snapNumCh = nch;
	if (slot->vmFs)
		*slot->vmFs = fs;
	if (slot->vmDevFs)
		*slot->vmDevFs = dev;
	if (slot->vmNumCh)
		*slot->vmNumCh = (float)nch;
	if (slot->vmNch)
		*slot->vmNch = (float)nch;
	LiveProg *prev = eel_active_load(jdsp);
	/* 原子换指针（P-085 acquire/release 发布；RT 块首只读一次） */
	eel_active_store(jdsp, slot);
	slot->retiredAt = 0;
	if (prev && prev != slot)
		prev->retiredAt = jdsp->eelProcCount + 1;
	jdsp->eelSwapProc = jdsp->eelProcCount;
}

/* 影子编译 + 原子换指针（兼容包装）。返回 1=成功并已换入；<0=失败
 * （活动快照不变，旧代码继续有效——这正是 B1 要的「编译失败不影响正在
 * 跑的音频」）。 */
static int LiveProgCompileAndSwap(JamesDSPLib *jdsp, char *codeTextInit, char *codeTextSlider, char *codeTextProcess)
{
	const float fs = jdsp->fs;
	const float devFs = (jdsp->trueSampleRate > 0.0f) ? jdsp->trueSampleRate : fs;
	const int numCh = (jdsp->numChannels > 0) ? jdsp->numChannels : 2;
	float sliders[64];
	LiveProgSnapshotActiveSliders(jdsp, sliders);
	LiveProg *slot = 0;
	int rc = LiveProgCompilePrepared(jdsp, codeTextInit, codeTextSlider,
	                                 codeTextProcess, fs, devFs, numCh,
	                                 sliders, &slot);
	if (rc != 1)
		return rc;
	LiveProgInstall(jdsp, slot, fs, devFs, numCh);
	return 1;
}

/* [PATCHED-AuraDSP P-039 2026-10-27] 多段分段解析辅助 */
static const char *find_sec_hdr(const char *code, const char *secName)
{
	size_t nameLen = strlen(secName);
	const char *p = code;
	while ((p = strstr(p, secName)) != NULL)
	{
		const char *lineStart = p;
		while (lineStart > code && (lineStart[-1] == ' ' || lineStart[-1] == '\t'))
			lineStart--;
		if (lineStart == code || lineStart[-1] == '\n' || lineStart[-1] == '\r')
		{
			char next = p[nameLen];
			if (next == 0 || next == '\r' || next == '\n' || next == ' ' || next == '\t')
				return p;
		}
		p += nameLen;
	}
	return NULL;
}

static const char *sec_skip_line(const char *hdr, size_t nameLen)
{
	const char *p = hdr + nameLen;
	while (*p && *p != '\n')
		p++;
	if (*p == '\n')
		p++;
	return p;
}

typedef struct {
	const char *name;
	const char *hdr;
	size_t nameLen;
	const char *bodyStart;
	size_t bodyLen;
} LiveProgSecItem;

/* 分段解析（纯局部操作，不碰 jdsp）。返回 1=成功并输出三段缓冲；
 * 0=缺 @init、-2=缺 @sample、-3=OOM。调用方负责 free 三段缓冲。 */
static int LiveProgParseSections(const char *eelCode,
                                 char **outInit, char **outSlider, char **outProcess)
{
	if (outInit) *outInit = 0;
	if (outSlider) *outSlider = 0;
	if (outProcess) *outProcess = 0;
	if (!eelCode)
		return 0;
	/* B1：不再持 jdsp_lock 编译。分段解析是纯局部操作。
	 * [PATCHED-AuraDSP P-039 2026-10-27] 支持 @init, @slider, @block, @sample 四大段 */
	long long strLen = (long long)strlen(eelCode);
	const char *initHdr = find_sec_hdr(eelCode, "@init");
	if (!initHdr)
		return 0;
	const char *sampleHdr = find_sec_hdr(eelCode, "@sample");
	if (!sampleHdr)
		return -2;
	const char *sliderHdr = find_sec_hdr(eelCode, "@slider");
	const char *blockHdr = find_sec_hdr(eelCode, "@block");

	LiveProgSecItem secs[4];
	int numSecs = 0;

	secs[numSecs].name = "@init";
	secs[numSecs].hdr = initHdr;
	secs[numSecs].nameLen = 5;
	numSecs++;

	secs[numSecs].name = "@sample";
	secs[numSecs].hdr = sampleHdr;
	secs[numSecs].nameLen = 7;
	numSecs++;

	if (sliderHdr)
	{
		secs[numSecs].name = "@slider";
		secs[numSecs].hdr = sliderHdr;
		secs[numSecs].nameLen = 7;
		numSecs++;
	}

	if (blockHdr)
	{
		secs[numSecs].name = "@block";
		secs[numSecs].hdr = blockHdr;
		secs[numSecs].nameLen = 6;
		numSecs++;
	}

	/* 按源码位置升序排序 */
	for (int i = 0; i < numSecs - 1; i++)
	{
		for (int j = 0; j < numSecs - 1 - i; j++)
		{
			if (secs[j].hdr > secs[j + 1].hdr)
			{
				LiveProgSecItem tmp = secs[j];
				secs[j] = secs[j + 1];
				secs[j + 1] = tmp;
			}
		}
	}

	/* 计算各段 body 范围（不截断有效分号，不残留下一个段标记） */
	for (int i = 0; i < numSecs; i++)
	{
		secs[i].bodyStart = sec_skip_line(secs[i].hdr, secs[i].nameLen);
		const char *nextHdr = (i + 1 < numSecs) ? secs[i + 1].hdr : (eelCode + strLen);
		if (nextHdr > secs[i].bodyStart)
			secs[i].bodyLen = (size_t)(nextHdr - secs[i].bodyStart);
		else
			secs[i].bodyLen = 0;
	}

	char *codeTextInit = (char*)malloc((size_t)strLen + 1);
	char *codeTextSlider = (char*)malloc((size_t)strLen + 1);
	char *codeTextProcess = (char*)malloc((size_t)strLen + 1);
	if (!codeTextInit || !codeTextSlider || !codeTextProcess)
	{
		free(codeTextInit);
		free(codeTextSlider);
		free(codeTextProcess);
		return -3;
	}
	codeTextInit[0] = 0;
	codeTextSlider[0] = 0;
	codeTextProcess[0] = 0;

	for (int i = 0; i < numSecs; i++)
	{
		if (strcmp(secs[i].name, "@init") == 0)
		{
			if (secs[i].bodyLen > 0)
			{
				memcpy(codeTextInit, secs[i].bodyStart, secs[i].bodyLen);
				codeTextInit[secs[i].bodyLen] = 0;
			}
		}
		else if (strcmp(secs[i].name, "@sample") == 0)
		{
			if (secs[i].bodyLen > 0)
			{
				memcpy(codeTextProcess, secs[i].bodyStart, secs[i].bodyLen);
				codeTextProcess[secs[i].bodyLen] = 0;
			}
		}
		else if (strcmp(secs[i].name, "@slider") == 0 || strcmp(secs[i].name, "@block") == 0)
		{
			if (secs[i].bodyLen > 0)
			{
				size_t curLen = strlen(codeTextSlider);
				if (curLen > 0)
				{
					codeTextSlider[curLen++] = '\n';
				}
				memcpy(codeTextSlider + curLen, secs[i].bodyStart, secs[i].bodyLen);
				codeTextSlider[curLen + secs[i].bodyLen] = 0;
			}
		}
	}
	if (outInit) *outInit = codeTextInit; else free(codeTextInit);
	if (outSlider) *outSlider = codeTextSlider; else free(codeTextSlider);
	if (outProcess) *outProcess = codeTextProcess; else free(codeTextProcess);
	return 1;
}

/* APP1-20 修法二：解析 + 影子槽编译（不换指针）。环境与滑块初值由调用方
 * 在 ctrl_mutex 内快照后传入；返回 1=成功并写 *out_slot，<0=错误码。 */
int LiveProgCompilePrepare(JamesDSPLib *jdsp, const char *eelCode,
                           float fs, float devFs, int numCh,
                           const float *sliders, LiveProg **out_slot)
{
	if (out_slot)
		*out_slot = 0;
	if (!jdsp || !eelCode)
		return -1;
	char *codeTextInit = 0;
	char *codeTextSlider = 0;
	char *codeTextProcess = 0;
	int prc = LiveProgParseSections(eelCode, &codeTextInit, &codeTextSlider, &codeTextProcess);
	if (prc != 1)
		return prc;
	float fallback[64];
	for (int i = 0; i < 64; ++i)
		fallback[i] = 0.0f;
	const float *initSliders = sliders ? sliders : fallback;
	int rc = LiveProgCompilePrepared(jdsp, codeTextInit, codeTextSlider,
	                                 codeTextProcess, fs, devFs, numCh,
	                                 initSliders, out_slot);
	free(codeTextInit);
	free(codeTextSlider);
	free(codeTextProcess);
	return rc;
}

int LiveProgStringParser(JamesDSPLib *jdsp, char *eelCode)
{
	char *codeTextInit = 0;
	char *codeTextSlider = 0;
	char *codeTextProcess = 0;
	int prc = LiveProgParseSections(eelCode, &codeTextInit, &codeTextSlider, &codeTextProcess);
	if (prc != 1)
		return prc;
	int errorMsg = LiveProgCompileAndSwap(jdsp, codeTextInit, codeTextSlider, codeTextProcess);
	free(codeTextInit);
	free(codeTextSlider);
	free(codeTextProcess);
	return errorMsg;
}
const char* checkErrorCode(int errCode)
{
	switch (errCode)
	{
	case 0:
		return "@init section not found";
	case -1:
		return "Syntax error at @init section";
	case -2:
		return "@sample section not found";
	case -3:
		return "Syntax error at @sample section";
	case -4:
		return "Engine busy (no free liveprog slot), retry";
	case -5:
		return "Syntax error at @slider section";
	default:
		return "No syntax errors detected";
	}
}
void LiveProgProcess(JamesDSPLib *jdsp, size_t n)
{
	/* [PATCHED-AuraDSP P-059] slider/block/sample 均在 RT guard 内执行。 */
	aura_eel_rt_guard_enter();
	/* B1：在途守卫双计数——RT 单写者，每块必过（stage_liveprog 恒在链中），
	 * 与 liveprogEnabled 无关：停用期间块边界也要放行影子槽复用。
	 * eelProcCount 供 retiredAt 边界判定；eelInFlight 证明无调用持有快照
	 * （入口 +1 / 出口 -1，lock 前缀全屏障）。 */
	jdsp->eelProcCount++;
	lp_inflight_inc(&jdsp->eelInFlight);
	if (jdsp->liveprogEnabled)
	{
		/* 块首一次读取活动快照；编译期换指针不影响本块后续样本 */
		LiveProg *eel = eel_active_load(jdsp);
		if (eel && eel->compileSucessfully && eel->codehandleProcess &&
		    eel->input1 && eel->input2)
		{
			/* [PATCHED-AuraDSP P-053] 托管预算按块补给：slider 与
			 * process 两句柄在每块开始时各补满 400 万次迭代。 */
			if (eel->codehandleSlider)
			{
				NSEEL_aura_budget_arm(eel->codehandleSlider, 4000000);
				NSEEL_code_execute(eel->codehandleSlider);
			}
			NSEEL_aura_budget_arm(eel->codehandleProcess, 4000000);
			for (size_t i = 0; i < n; i++)
			{
				*eel->input1 = jdsp->tmpBuffer[0][i];
				*eel->input2 = jdsp->tmpBuffer[1][i];
				NSEEL_code_execute(eel->codehandleProcess);
				/* [PATCHED-AuraDSP P-082 2026-12-10] 与多声道路径（M2）
				 * 和链尾卫士同口径：non-finite 归零、有限值钳 ±10，
				 * 防止脚本输出污染常开级状态（NaN 会永久滞留）。 */
				float lp_l = (float)*eel->input1;
				float lp_r = (float)*eel->input2;
				if (!isfinite(lp_l)) lp_l = 0.0f;
				else if (lp_l > 10.0f) lp_l = 10.0f;
				else if (lp_l < -10.0f) lp_l = -10.0f;
				if (!isfinite(lp_r)) lp_r = 0.0f;
				else if (lp_r > 10.0f) lp_r = 10.0f;
				else if (lp_r < -10.0f) lp_r = -10.0f;
				jdsp->tmpBuffer[0][i] = lp_l;
				jdsp->tmpBuffer[1][i] = lp_r;
			}
		}
	}
	lp_inflight_dec(&jdsp->eelInFlight);
	aura_eel_rt_guard_leave();
}
