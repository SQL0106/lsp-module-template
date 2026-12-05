package com.example.lspmodule;

import android.os.Bundle;
import android.util.Log;

import java.lang.reflect.Method;

import io.github.libxposed.api.XposedInterface;
import io.github.libxposed.api.XposedInterface.Chain;
import io.github.libxposed.api.XposedInterface.HookHandle;
import io.github.libxposed.api.XposedInterface.Hooker;
import io.github.libxposed.api.XposedModule;
import io.github.libxposed.api.XposedModuleInterface.HotReloadedParam;
import io.github.libxposed.api.XposedModuleInterface.HotReloadingParam;
import io.github.libxposed.api.XposedModuleInterface.ModuleLoadedParam;
import io.github.libxposed.api.XposedModuleInterface.PackageLoadedParam;

/**
 * 通用入口骨架（libxposed API 102）。
 *
 * 来源：官方 example `app/src/main/java/io/github/libxposed/example/ModuleMain.java` 的生命周期、
 * hook 与热重载写法；`libxposed/api` 的 package-info.java（entry 文件、detach 建议、hook 模型）。
 * 官方 example 用 String 传代，这里按 API 102 的通行做法改用 Bundle。
 * 改下面三个常量 + scope.list 就能当真实模块用；本文件不绑定业务。
 */
public final class HookEntry extends XposedModule {

    private static final String TAG = "LspTemplate";

    // ==== 改这里：目标进程 / 目标类 / 目标方法（类必须属于 scope.list 的包）====
    private static final String TARGET_PKG = "com.example.targetapp";
    private static final String TARGET_CLASS = "com.example.targetapp.MainActivity";
    private static final String TARGET_METHOD = "onCreate";

    /** 热重载代数：经 Bundle 跨代传递，只为日志/状态，不参与 hook 决策。 */
    private static final String KEY_GENERATION = "generation";
    private static volatile int sGeneration = 0;
    /** 目标进程的 classloader：onPackageLoaded 缓存，热重载后从 ActivityThread 重解析。 */
    private static volatile ClassLoader sHostLoader;

    // 日志统一走 libxposed 的 log(priority, tag, msg)，会出现在管理器日志里。
    private void log(String msg) { log(Log.INFO, TAG, msg); }
    private void log(String msg, Throwable t) { log(Log.ERROR, TAG, msg, t); }

    // 1) 模块被加载：只记录。package-info 明确要求 onModuleLoaded 之前不做初始化。
    @Override
    public void onModuleLoaded(ModuleLoadedParam param) {
        log("module loaded: process=" + param.getProcessName()
                + ", api=" + XposedInterface.LIB_API
                + ", framework=" + getFrameworkName());
    }

    // 2) 包加载：缓存 classloader，只在目标进程装 hook（scope 注入该包的所有进程）。
    @Override
    public void onPackageLoaded(PackageLoadedParam param) {
        if (!TARGET_PKG.equals(param.getPackageName())) return;
        sHostLoader = param.getDefaultClassLoader();
        if (!isTargetProcess()) {
            log("skip process " + currentProcessName() + " (hook only in " + TARGET_PKG + ")");
            detach();  // package-info 建议：不需要的进程直接 detach，停止后续回调
            return;
        }
        installHooks("onPackageLoaded");
    }

    // 3) 装 hook：反射找方法，OkHttp 风格 chain 拦截（hook 模型见 package-info）；失败只打日志。
    private void installHooks(String reason) {
        ClassLoader cl = sHostLoader;
        if (cl == null) { log("no classloader yet, skip (" + reason + ")"); return; }
        try {
            Method target = null;
            for (Method m : Class.forName(TARGET_CLASS, false, cl).getDeclaredMethods()) {
                if (TARGET_METHOD.equals(m.getName())) { target = m; break; }
            }
            if (target == null) {
                log("method not found: " + TARGET_CLASS + "#" + TARGET_METHOD);
                return;
            }
            hook(target).setId("template-" + TARGET_METHOD).intercept(new Hooker() {
                @Override
                public Object intercept(Chain chain) throws Throwable {
                    log("before " + chain.getExecutable() + ", this=" + chain.getThisObject());
                    Object result = chain.proceed();  // 调原方法；改参数用 chain.proceed(newArgs)
                    log("after, result=" + result);   // void 方法原样返回 null
                    return result;
                }
            });
            log("hook installed (" + reason + "): " + TARGET_CLASS + "#" + TARGET_METHOD);
        } catch (Throwable t) {
            log("hook install failed (" + reason + ")", t);
        }
    }

    // 4) 热重载卸载前：停掉自己的线程/监听器（模板没有），状态经 Bundle 交出去并同意重载。
    @Override
    public boolean onHotReloading(HotReloadingParam param) {
        Bundle state = new Bundle();
        state.putInt(KEY_GENERATION, sGeneration);
        param.setSavedInstanceState(state);
        log("hot reloading: generation=" + sGeneration + " handed over");
        return true;  // 返回 false = 框架放弃热重载，退回 force-stop 目标进程
    }

    // 5) 热重载完成（新代码/新 classloader）：不重放 onModuleLoaded，重新解析并装 hook。
    @Override
    public void onHotReloaded(HotReloadedParam param) {
        Object saved = param.getSavedInstanceState();
        int prev = saved instanceof Bundle ? ((Bundle) saved).getInt(KEY_GENERATION, -1) : -1;
        sGeneration = Math.max(prev + 1, sGeneration + 1);
        // 旧代 handle 由框架传进来，unhook 兜底；官方 example 的写法即 getOldHookHandles().forEach
        if (param.getOldHookHandles() != null) {
            for (HookHandle h : param.getOldHookHandles()) {
                try { h.unhook(); } catch (Throwable ignored) { }
            }
        }
        log("hot reloaded: generation=" + sGeneration + ", process=" + param.getProcessName());
        ClassLoader cl = resolveHostLoader();
        if (cl != null) sHostLoader = cl;
        installHooks("onHotReloaded");
    }

    /** 默认进程名拿不到时按主进程处理，避免静默不装 hook。 */
    private static boolean isTargetProcess() {
        String p = currentProcessName();
        return p == null || TARGET_PKG.equals(p);
    }

    // android.app.Application.getProcessName() 是静态方法（API 28+，本模板 minSdk 31）。
    private static String currentProcessName() {
        try {
            return (String) Class.forName("android.app.Application")
                    .getMethod("getProcessName").invoke(null);
        } catch (Throwable t) {
            return null;
        }
    }

    // 热重载后模块由新 classloader 加载、旧静态字段失效：从已 attach 的 Application 重取宿主 loader
    //（社区模板 ChaliceChore/Lsposed-Module-Template 走 ActivityThread.currentApplication()，同一条路）。
    private static ClassLoader resolveHostLoader() {
        try {
            Class<?> at = Class.forName("android.app.ActivityThread");
            Object thread = at.getMethod("currentActivityThread").invoke(null);
            Object app = at.getMethod("getApplication").invoke(thread);
            if (app != null) return app.getClass().getClassLoader();
        } catch (Throwable ignored) { }
        return null;
    }
}