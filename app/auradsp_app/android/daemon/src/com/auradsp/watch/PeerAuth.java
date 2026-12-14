package com.auradsp.watch;

/**
 * 守护进程对端鉴权的纯判定（AND-01，审查登记 2026-12-12）。
 *
 * 抽象命名空间 socket 没有文件权限这道门：任何本地进程都能连上
 * "auradsp-watch"，而命令面能下发 start / uids / param / stop——等于把
 * 「给哪些应用挂音效、挂什么参数、何时停」交给了任意应用。守护进程
 * 因此只认一个所有者：拉起它的那个 App 进程的 uid，由启动参数带入。
 *
 * 对端 uid 取自内核的对端凭据（LocalSocket.getPeerCredentials，对端
 * 伪造不了），比对逻辑全在这里，不依赖任何 Android API——可以在主机
 * JVM 上直接编译运行。test/smoke/smoke_android_daemon_peer_auth.py 把
 * 真实源码接上夹具验证，并带反向对照（改成放行必须判红）。
 */
public final class PeerAuth {
    private PeerAuth() {}

    /** 解析启动参数里的所有者 uid；缺失或非法返回 -1。 */
    public static int parseOwnerUid(String[] args) {
        if (args == null || args.length < 1) return -1;
        try {
            return Integer.parseInt(args[0].trim());
        } catch (NumberFormatException e) {
            return -1;
        }
    }

    /** 所有者 uid 是否有效。守护进程不得在无主状态下运行（失败关闭）。 */
    public static boolean ownerUidValid(int ownerUid) {
        return ownerUid > 0;
    }

    /**
     * 只认所有者本人。root（uid 0）、system、shell 一律不放行：root 要用
     * 可以先 setuid 成所有者再连，不需要在这里开后门；无主状态恒拒绝。
     */
    public static boolean isAllowed(int peerUid, int ownerUid) {
        return ownerUidValid(ownerUid) && peerUid == ownerUid;
    }
}
