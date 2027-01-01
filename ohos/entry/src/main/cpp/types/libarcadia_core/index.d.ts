/**
 * Entry points of the ArcadiaPlus engine for the VPN extension process.
 *
 * These functions are implemented in `napi_init.cpp` (NAPI wrapper) on top of
 * the Rust crate in `rust/src/ohos_ffi.rs`; the integer codes each returns are
 * documented there (`0` is success, negative names the failed stage).
 */
export const startVpn: (
  configPath: string,
  geoipPath: string,
  logPath: string,
  tunFd: number,
  protectProcess: boolean,
  mode: string
) => Promise<number>;
export const stopVpn: () => Promise<number>;
export const networkChanged: (addresses?: string) => Promise<number>;
export const isRunning: () => boolean;
export const query: (command: string, argument: string) => string | null;
export const rules: (argument: string) => Promise<string | null>;
export const measureSpeed: (ticket: string) => Promise<string | null>;
export const measureLatency: (request: string) => Promise<string | null>;
export const selector: (group: string, member?: string) => string | null;
export const setProxyMode: (mode: string) => number;
export const setProtectCallback: (callback?: (fd: number, ticket: number) => void) => number;
export const completeProtect: (ticket: number, success: boolean) => void;
