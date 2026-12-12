package org.arcadia.validation;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Context;
import android.content.Intent;
import android.net.ConnectivityManager;
import android.net.LinkProperties;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.os.Bundle;
import android.os.Process;
import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;
import java.io.InputStream;
import java.net.Inet6Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Proxy;
import java.net.Socket;
import java.net.SocketException;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.UUID;
import javax.net.ssl.HttpsURLConnection;

/** Runs outside the VPN application's UID; platform TLS verification stays enabled. */
public final class NetworkProbe extends Instrumentation {
    private static final String[] HOSTS = {
        "jpushsc.m.jd.com", "pool.ntp.org", "github.com", "www.gstatic.com", "www.baidu.com"
    };
    private static final String[] TARGETS = {
        "https://github.com/", "https://www.gstatic.com/generate_204", "https://www.baidu.com/"
    };
    private final StringBuilder report = new StringBuilder();
    private Bundle options;

    @Override
    public void onCreate(Bundle arguments) {
        options = arguments == null ? new Bundle() : arguments;
        start();
    }

    private void emit(String line) {
        android.util.Log.i("ArcadiaVpnProbe", line);
        report.append(line).append('\n');
        Bundle status = new Bundle();
        status.putString("stream", line + "\n");
        sendStatus(0, status);
    }

    private static long elapsedMillis(long begin) {
        return (System.nanoTime() - begin) / 1_000_000;
    }

    private void requireVpn() throws Exception {
        ConnectivityManager manager = (ConnectivityManager)
                getContext().getSystemService(Context.CONNECTIVITY_SERVICE);
        Network network = manager.getActiveNetwork();
        NetworkCapabilities capabilities = manager.getNetworkCapabilities(network);
        LinkProperties links = manager.getLinkProperties(network);
        if (Process.myUid() < 10000 || capabilities == null
                || !capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
                || links == null
                || !links.getDnsServers().contains(InetAddress.getByName("198.18.0.2"))) {
            throw new Exception("Probe is not an ordinary app on the expected VPN network");
        }
        emit("VPN uid=" + Process.myUid() + " network=" + network
                + " interface=" + links.getInterfaceName() + " OK");
    }

    private boolean resolve(String host) {
        long begin = System.nanoTime();
        try {
            InetAddress[] addresses = InetAddress.getAllByName(host);
            if (addresses.length == 0) throw new Exception("No addresses");
            int ipv6 = 0;
            for (InetAddress address : addresses) {
                if (address instanceof Inet6Address) ipv6++;
            }
            emit("DNS host=" + host + " ipv4=" + (addresses.length - ipv6) + " ipv6=" + ipv6
                    + " ms=" + elapsedMillis(begin) + " OK");
            return true;
        } catch (Exception error) {
            emit("DNS host=" + host + " ms=" + elapsedMillis(begin) + " FAIL " + error);
            return false;
        }
    }

    private boolean request(String target) {
        HttpsURLConnection connection = null;
        long begin = System.nanoTime();
        long bytes = 0;
        String phase = "connect/headers";
        try {
            connection = connect(target);
            int code = connection.getResponseCode();
            int expected = target.endsWith("generate_204") ? 204 : 200;
            if (code != expected) {
                throw new Exception("Expected HTTP " + expected + ", received " + code);
            }
            phase = "response body";
            try (InputStream input = connection.getInputStream()) {
                byte[] buffer = new byte[16384];
                for (int count; (count = input.read(buffer)) != -1;) bytes += count;
            }
            emit("HTTPS url=" + target + " status=" + code + " bytes=" + bytes
                    + " ms=" + elapsedMillis(begin) + " cipher=" + connection.getCipherSuite() + " OK");
            return true;
        } catch (Exception error) {
            emit("HTTPS url=" + target + " ms=" + elapsedMillis(begin)
                    + " phase=" + phase + " bytes=" + bytes + " FAIL " + error);
            return false;
        } finally {
            if (connection != null) connection.disconnect();
        }
    }

    private static boolean isConnectionReset(SocketException error) {
        Throwable cause = error.getCause();
        if (cause instanceof ErrnoException) {
            return ((ErrnoException) cause).errno == OsConstants.ECONNRESET;
        }
        // Android's socket implementation can strip the original errno.
        return "Connection reset".equals(error.getMessage());
    }

    /** The fixture accepts only documentation addresses and echoes a fresh challenge. */
    private boolean checkLocalRoute(String host, String route) {
        boolean reject = route.equals("rule") && host.equals("198.51.100.77");
        String peer = route.equals("global") ? "ViaGlobal" : "ViaRule";
        String challenge = "arcadia-" + UUID.randomUUID() + "\n";
        try (Socket client = new Socket(Proxy.NO_PROXY)) {
            client.connect(new InetSocketAddress(InetAddress.getByName(host), 8443), 5500);
            client.setSoTimeout(5500);
            client.getOutputStream().write(challenge.getBytes(StandardCharsets.US_ASCII));
            InputStream input = client.getInputStream();
            String result = peer;
            if (reject) {
                // REJECT drops the accepted stream. Only the first read after a
                // successful connect and write may report FIN or ECONNRESET.
                try {
                    if (input.read() != -1) throw new Exception("Unexpected response to REJECT");
                    result = "EOF";
                } catch (SocketException error) {
                    if (!isConnectionReset(error)) throw error;
                    result = "RST";
                }
            } else {
                byte[] expected = (peer + ":" + challenge).getBytes(StandardCharsets.US_ASCII);
                for (byte value : expected) {
                    if (input.read() != value) throw new Exception("Unexpected peer response");
                }
            }
            emit("TCP host=" + host + " result=" + result + " OK");
            return true;
        } catch (Exception error) {
            emit("TCP host=" + host + " FAIL " + error);
            return false;
        }
    }

    private static HttpsURLConnection connect(String target) throws Exception {
        HttpsURLConnection connection = (HttpsURLConnection) new URL(target).openConnection(Proxy.NO_PROXY);
        connection.setConnectTimeout(15000);
        connection.setReadTimeout(15000);
        connection.setUseCaches(false);
        connection.setInstanceFollowRedirects(false);
        connection.setRequestProperty("User-Agent", "ArcadiaPlus-Device-Validation/1.0");
        return connection;
    }

    private boolean verifyExit(String family, String target) {
        String expected = options.getString(family);
        if (expected == null) return true;
        HttpsURLConnection connection = null;
        try {
            connection = connect(target);
            int status = connection.getResponseCode();
            if (status != 200) {
                emit("EXIT " + family + " FAIL status=" + status);
                return false;
            }
            try (InputStream input = connection.getInputStream()) {
                byte[] bytes = new byte[64];
                int length = 0;
                while (length < bytes.length) {
                    int count = input.read(bytes, length, bytes.length - length);
                    if (count == -1) break;
                    length += count;
                }
                String address = new String(bytes, 0, length, StandardCharsets.US_ASCII).trim();
                int af = family.equals("ipv6") ? OsConstants.AF_INET6 : OsConstants.AF_INET;
                InetAddress actual = Os.inet_pton(af, address);
                if (length == bytes.length || actual == null) {
                    emit("EXIT " + family + " FAIL invalid address response");
                    return false;
                }
                if (!actual.equals(Os.inet_pton(af, expected))) {
                    emit("EXIT " + family + " FAIL address differs from expected");
                    return false;
                }
            }
            emit("EXIT " + family + " OK");
            return true;
        } catch (Exception error) {
            emit("EXIT " + family + " FAIL " + error.getClass().getSimpleName());
            return false;
        } finally {
            if (connection != null) connection.disconnect();
        }
    }

    @Override
    public void onStart() {
        int failed = 0;
        Activity foreground = null;
        try {
            String localRoute = options.getString("localRoute");
            if (localRoute == null) {
                foreground = startActivitySync(new Intent(getTargetContext(), ProbeActivity.class)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            }
            int delay = Math.max(0, Math.min(600, Integer.parseInt(options.getString("delay", "0"))));
            emit("READY delay_seconds=" + delay);
            if (delay > 0) Thread.sleep(delay * 1000L);
            requireVpn();
            int rounds = Math.max(1, Math.min(10, Integer.parseInt(options.getString("rounds", "1"))));
            for (int round = 0; round < rounds; round++) {
                emit("ROUND " + (round + 1));
                if (localRoute != null) {
                    for (String host : new String[] {"192.0.2.7", "2001:db8::7", "198.51.100.77"}) {
                        if (!checkLocalRoute(host, localRoute)) failed++;
                    }
                    requireVpn();
                    continue;
                }
                for (String host : HOSTS) {
                    if (!resolve(host)) failed++;
                }
                for (String target : TARGETS) {
                    if (!request(target)) failed++;
                }
                if (!verifyExit("ipv4", "https://api-ipv4.ip.sb/ip")) failed++;
                if (!verifyExit("ipv6", "https://api6.ipify.org/")) failed++;
                requireVpn();
            }
        } catch (Exception error) {
            failed++;
            emit("SETUP FAIL " + error);
        } finally {
            if (foreground != null) {
                getTargetContext().stopService(new Intent(getTargetContext(), ProbeService.class));
                Activity activity = foreground;
                runOnMainSync(activity::finish);
            }
        }
        emit("RESULT failures=" + failed);
        Bundle result = new Bundle();
        result.putString("report", report.toString());
        result.putInt("failures", failed);
        finish(failed == 0 ? Activity.RESULT_OK : Activity.RESULT_CANCELED, result);
    }
}
