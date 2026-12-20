package com.blueokanna.arcadiaplus;

import android.os.Build;
import android.os.Process;
import androidx.annotation.Keep;

/** Minimal app_process entry point. Never extract privileged code to writable storage. */
@Keep
public final class ClassifierLoader {
    private ClassifierLoader() {}
    private static native int changePin(boolean install, int uid);

    public static void main(String[] args) {
        if (Process.myUid() != 0 || args.length != 2 ||
                !("load".equals(args[0]) || "remove".equals(args[0]))) {
            System.exit(2);
        }
        String apk = System.getenv("CLASSPATH");
        if (apk == null || !apk.startsWith("/data/app/") || !apk.endsWith("/base.apk") ||
                apk.contains(":") || apk.contains("..")) {
            System.exit(2);
        }
        int uid = Integer.parseInt(args[1]);
        String[] abis = Process.is64Bit() ? Build.SUPPORTED_64_BIT_ABIS : Build.SUPPORTED_32_BIT_ABIS;
        for (String abi : abis) {
            try {
                System.load(apk + "!/lib/" + abi + "/libarcadia_bpf.so");
            } catch (UnsatisfiedLinkError missing) {
                continue;
            }
            System.exit(changePin("load".equals(args[0]), uid));
        }
        System.exit(1);
    }
}
