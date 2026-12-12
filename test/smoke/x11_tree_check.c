/*
 * x11_tree_check.c — 门禁 [editor] 节的 X 侧见证工具。
 *
 * 连当前 DISPLAY，递归遍历根窗口树。每个有名窗口输出两行：
 *   #win id=<id> parent=<parent-id> name=<WM_NAME>   （结构化见证）
 *   <WM_NAME>                                        （兼容旧消费方）
 * 结构化行带窗口 id 与父 id（TST1-58）：只打名字时，残留的同名
 * 窗口（上轮未关/别的进程）也能满足断言；消费方应核对子窗口的
 * parent 指向本轮容器窗口。名字中的换行替换为空格，防伪造行。
 * 退出码：0 = 已连接并遍历；1 = 连不上显示。
 *
 * 不依赖 libx11-dev：X11 类型/函数按稳定 ABI 自带声明，链接以
 * -l:libX11.so.6 直指运行时 SONAME（CI 的 J3 无 X11 开发包）。
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "x11_min.h"

/* 遍历期间窗口可能被销毁：默认 X 错误 handler 会 exit 整个见证
 * 进程（TST1-58），装只记录不退出的 handler。 */
typedef int (*x_error_handler)(Display *, void *);
x_error_handler XSetErrorHandler(x_error_handler handler);
static int on_x_error(Display *dpy, void *event) {
    (void)dpy;
    (void)event;
    return 0;
}

static void print_name(Window win, Window parent, const char *name) {
    char clean[512];
    size_t i;
    for (i = 0; name[i] && i + 1 < sizeof(clean); ++i) {
        char c = name[i];
        clean[i] = (c == '\n' || c == '\r') ? ' ' : c;
    }
    clean[i] = '\0';
    printf("#win id=%lu parent=%lu name=%s\n", (unsigned long)win,
           (unsigned long)parent, clean);
    printf("%s\n", clean);
}

static void walk(Display *dpy, Window win, Window parent, int depth) {
    char *name = NULL;
    if (XFetchName(dpy, win, &name) && name) {
        print_name(win, parent, name);
        XFree(name);
    }
    Window root = 0, tree_parent = 0, *children = NULL;
    unsigned n = 0;
    if (depth < 8 && XQueryTree(dpy, win, &root, &tree_parent, &children, &n)) {
        for (unsigned i = 0; i < n; ++i) walk(dpy, children[i], win, depth + 1);
        if (children) XFree(children);
    }
}

int main(void) {
    XSetErrorHandler(on_x_error);
    Display *dpy = XOpenDisplay(NULL);
    if (!dpy) return 1;
    walk(dpy, XRootWindow(dpy, XDefaultScreen(dpy)), 0, 0);
    XCloseDisplay(dpy);
    return 0;
}
