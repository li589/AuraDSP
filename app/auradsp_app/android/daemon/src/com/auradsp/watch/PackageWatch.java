package com.auradsp.watch;

/**
 * 包身份巡检的纯判定（finding-20）。
 *
 * <p>卸载后重装可能分配到新的 appId；只检查 {@code pm path} 会把这种情况
 * 当成“包仍在”，使旧 root 守护进程继续持有 socket 和效果会话。巡检因此
 * 必须同时比较完整 UID，而不只是包名。</p>
 *
 * <p>本类不依赖 Android API，主机 JVM 夹具可直接编译。命令非零退出、
 * 超时或输出畸形属于“暂时无法确认”，不能在第一次抖动时误杀守护进程；
 * 连续失败达到上限后再退出。明确的空包列表或 UID 变化则立即退出。</p>
 */
public final class PackageWatch {
    public static final int OK = 0;
    public static final int RETRY = 1;
    public static final int PACKAGE_GONE = 2;
    public static final int OWNER_UID_CHANGED = 3;
    public static final int UNAVAILABLE = 4;

    public static final int FAILURE_LIMIT = 3;
    public static final int INVALID_UID = -2;
    public static final int PACKAGE_NOT_FOUND = -1;
    public static final String PKG = "com.auradsp.app";

    private static final int PER_USER_RANGE = 100000;
    private static final String PACKAGE_PREFIX = "package:";
    private static final String UID_PREFIX = "uid:";

    private int consecutiveFailures;

    public PackageWatch() {
    }

    public int failureCount() {
        return consecutiveFailures;
    }

    /** 完整 uid 拆出 Android userId（工作资料/多用户不能只查 user 0）。 */
    public static int userIdForUid(int uid) {
        return uid / PER_USER_RANGE;
    }

    /**
     * 解析 {@code pm list packages -U} 中目标包的 uid。
     *
     * @return 非负 uid；目标包未出现返回 {@link #PACKAGE_NOT_FOUND}；
     *         出现目标包但 uid 字段缺失/非法返回 {@link #INVALID_UID}。
     */
    public static int parsePackageUid(String output, String packageName) {
        if (output == null || packageName == null || packageName.isEmpty()) {
            return PACKAGE_NOT_FOUND;
        }
        for (String rawLine : output.split("\\n")) {
            String line = rawLine.trim();
            if (!line.startsWith(PACKAGE_PREFIX)) continue;
            String[] fields = line.split("\\s+");
            if (fields.length < 1
                    || !fields[0].equals(PACKAGE_PREFIX + packageName)) {
                continue;
            }
            for (int i = 1; i < fields.length; i++) {
                if (!fields[i].startsWith(UID_PREFIX)) continue;
                try {
                    int uid = Integer.parseInt(
                        fields[i].substring(UID_PREFIX.length()));
                    return uid >= 0 ? uid : INVALID_UID;
                } catch (NumberFormatException e) {
                    return INVALID_UID;
                }
            }
            return INVALID_UID;
        }
        return PACKAGE_NOT_FOUND;
    }

    /** 进程执行异常/超时也走同一套连续失败计数。 */
    public synchronized int noteFailure() {
        consecutiveFailures += 1;
        return consecutiveFailures >= FAILURE_LIMIT ? UNAVAILABLE : RETRY;
    }

    /**
     * 根据一次成功启动并结束的 pm 进程结果更新状态。
     *
     * @param exitCode pm 退出码；非 0 不得把空输出解释成“包消失”
     * @param output 合并 stderr 后的全部输出
     * @param ownerUid 启动时记录的完整 App uid
     */
    public synchronized int observe(int exitCode, String output, int ownerUid) {
        if (exitCode != 0) {
            return noteFailure();
        }
        int currentUid = parsePackageUid(output, PKG);
        if (currentUid == INVALID_UID) {
            return noteFailure();
        }
        if (currentUid == PACKAGE_NOT_FOUND) {
            // rc=0 且输出为空才是可靠的“没有匹配包”。若有警告/畸形文本，
            // 不能把解析失败当成卸载，避免一次 ROM 输出变化误杀。
            if (output != null && output.trim().isEmpty()) {
                return PACKAGE_GONE;
            }
            return noteFailure();
        }
        if (currentUid != ownerUid) {
            return OWNER_UID_CHANGED;
        }
        consecutiveFailures = 0;
        return OK;
    }
}
