package org.arcadia.validation;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Context;
import android.content.Intent;
import android.net.ConnectivityManager;
import android.net.LinkProperties;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.RouteInfo;
import android.os.Build;
import android.os.Bundle;
import android.os.Process;
import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.InputStream;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.Inet6Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.NetworkInterface;
import java.net.Proxy;
import java.net.Socket;
import java.net.SocketException;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.UUID;
import java.util.concurrent.ThreadLocalRandom;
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

    // A link-local IPv6 multicast send needs a scope. Binding it to Wi-Fi
    // would select the answer in advance, so check the VPN route for that
    // family and exercise unbound UDP sockets for IPv4 instead.
    private void checkLanDiscovery(String nonce) throws Exception {
        ConnectivityManager manager = (ConnectivityManager)
                getContext().getSystemService(Context.CONNECTIVITY_SERVICE);
        LinkProperties vpn = manager.getLinkProperties(manager.getActiveNetwork());
        if (vpn == null || vpn.getInterfaceName() == null) throw new Exception("Missing VPN link");
        if (!nonce.matches("[0-9a-f]{32}")) throw new Exception("Invalid discovery marker");
        byte[] marker = nonce.getBytes(StandardCharsets.US_ASCII);
        String[] targets = {"192.0.2.7", "2001:db8::7", "ff02::fb", "224.0.0.167", "224.0.0.251",
                            "224.0.0.252", "239.255.255.250", "255.255.255.255"};
        int[] ports = {0, 0, 0, 53317, 5353, 5355, 1900, 53317};
        for (int i = 0; i < targets.length; i++) {
            InetAddress address = InetAddress.getByName(targets[i]);
            RouteInfo best = null;
            for (RouteInfo route : vpn.getRoutes()) {
                if (route.matches(address) && (best == null || route.getDestination().getPrefixLength()
                        > best.getDestination().getPrefixLength())) best = route;
            }
            boolean capture = i < 2;
            if (Build.VERSION.SDK_INT >= 33) {
                int expected = capture ? RouteInfo.RTN_UNICAST : RouteInfo.RTN_THROW;
                if (best == null || best.getType() != expected) throw new Exception("Unexpected VPN route " + targets[i]);
            } else if ((best != null) != capture) {
                throw new Exception("Unexpected VPN route " + targets[i]);
            }
            String result = capture ? "captured" : "excluded";
            if (ports[i] != 0) {
                try (DatagramSocket socket = new DatagramSocket()) {
                    socket.setBroadcast(true);
                    socket.connect(new InetSocketAddress(address, ports[i]));
                    NetworkInterface nic = NetworkInterface.getByInetAddress(socket.getLocalAddress());
                    if (nic == null || nic.isLoopback() || nic.getName().equals(vpn.getInterfaceName())) {
                        throw new Exception("Unexpected UDP source interface for " + targets[i]);
                    }
                    socket.send(new DatagramPacket(marker, marker.length));
                    result += " sent=" + nic.getName();
                }
            }
            emit("ROUTE " + targets[i] + " " + result + " OK");
        }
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

    // A successful TCP connect to the user-space stack does not prove a
    // packet escaped. The companion listener checks for the unique payload.
    private boolean sendMarker(int port, boolean tcp, String nonce) {
        String label = "GUARD " + (tcp ? "TCP" : "UDP") + " port=" + port;
        byte[] payload = nonce.getBytes(StandardCharsets.US_ASCII);
        boolean written = false;
        try {
            InetSocketAddress target = new InetSocketAddress(InetAddress.getByName("10.0.2.2"), port);
            if (tcp) {
                try (Socket socket = new Socket(Proxy.NO_PROXY)) {
                    socket.connect(target, 3000);
                    socket.getOutputStream().write(payload);
                    written = true;
                    socket.setSoTimeout(2000);
                    if (socket.getInputStream().read() >= 0 && port == 853) {
                        emit(label + " FAIL unexpected reply");
                        return false;
                    }
                }
            } else {
                try (DatagramSocket socket = new DatagramSocket()) {
                    socket.connect(target);
                    socket.send(new DatagramPacket(payload, payload.length));
                }
            }
            emit(label + " sent");
            return true;
        } catch (java.io.IOException error) {
            // A local send failure (e.g. EPERM before Android activates a new
            // probe UID) cannot establish that Corduit rejected the packet.
            boolean closed = port == 853 && written;
            emit(label + (closed ? " closed " : " FAIL ") + error);
            return closed;
        }
    }

    private InetAddress queryAddress(String server, boolean tcp, String host, boolean unavailable) {
        String label = "DNS " + (tcp ? "TCP" : "UDP") + " server=" + server + " host=" + host;
        try {
            InetSocketAddress destination = new InetSocketAddress(InetAddress.getByName(server), 53);
            int id = ThreadLocalRandom.current().nextInt(65536);
            ByteArrayOutputStream buffer = new ByteArrayOutputStream();
            DataOutputStream question = new DataOutputStream(buffer);
            question.writeShort(id);
            question.writeShort(0x0100);
            question.writeShort(1);
            question.write(new byte[6]);
            for (String part : host.split("\\.")) {
                question.writeByte(part.length());
                question.writeBytes(part);
            }
            question.writeByte(0);
            question.writeShort(1);
            question.writeShort(1);
            byte[] query = buffer.toByteArray();
            byte[] response;
            if (tcp) {
                try (Socket socket = new Socket(Proxy.NO_PROXY)) {
                    socket.connect(destination, 5000);
                    socket.setSoTimeout(12000);
                    DataOutputStream output = new DataOutputStream(socket.getOutputStream());
                    output.writeShort(query.length);
                    output.write(query);
                    DataInputStream input = new DataInputStream(socket.getInputStream());
                    response = new byte[input.readUnsignedShort()];
                    input.readFully(response);
                }
            } else {
                try (DatagramSocket socket = new DatagramSocket()) {
                    socket.connect(destination);
                    socket.setSoTimeout(12000);
                    socket.send(new DatagramPacket(query, query.length));
                    DatagramPacket packet = new DatagramPacket(new byte[512], 512);
                    socket.receive(packet);
                    response = Arrays.copyOf(packet.getData(), packet.getLength());
                }
            }
            DataInputStream reply = new DataInputStream(new ByteArrayInputStream(response));
            if (reply.readUnsignedShort() != id) throw new Exception("Wrong DNS transaction ID");
            int flags = reply.readUnsignedShort();
            int questions = reply.readUnsignedShort();
            int answers = reply.readUnsignedShort();
            int rcode = flags & 15;
            if ((flags & 0xfa00) != 0x8000 || questions != 1 || rcode != (unavailable ? 2 : 0)
                    || answers != (unavailable ? 0 : 1)) {
                throw new Exception("Unexpected DNS response code=" + rcode + " answers=" + answers);
            }
            if (reply.readInt() != 0 || response.length < query.length ||
                    !Arrays.equals(Arrays.copyOfRange(query, 12, query.length),
                            Arrays.copyOfRange(response, 12, query.length))) {
                throw new Exception("Unexpected DNS question or extra sections");
            }
            reply.skipBytes(query.length - 12);
            InetAddress address = null;
            if (!unavailable) {
                if (reply.available() == 16) {
                    if (reply.readUnsignedShort() != 0xc00c) throw new Exception("Wrong owner pointer");
                } else {
                    byte[] owner = new byte[query.length - 16];
                    reply.readFully(owner);
                    if (!Arrays.equals(owner, Arrays.copyOfRange(query, 12, query.length - 4))) {
                        throw new Exception("Wrong answer owner");
                    }
                }
                if (reply.readInt() != 0x00010001) throw new Exception("Expected an IN A answer");
                reply.readInt(); // TTL
                if (reply.readUnsignedShort() != 4) throw new Exception("Invalid A record length");
                byte[] ip = new byte[4];
                reply.readFully(ip);
                address = InetAddress.getByAddress(ip);
            }
            if (reply.available() != 0) throw new Exception("Trailing DNS bytes");
            if (!unavailable && host.equals("vpn-dns-check.test") &&
                    !address.equals(InetAddress.getByName("192.0.2.53"))) {
                throw new Exception("The configured hosts answer was not returned");
            }
            emit(label + " rcode=" + rcode + " OK");
            return address;
        } catch (Exception error) {
            throw new IllegalStateException(label + " FAIL " + error, error);
        }
    }

    private boolean checkDnsBoundary(String server, boolean tcp, boolean unavailable) {
        try {
            queryAddress(server, tcp, unavailable ? "failed-vpn-check.test" : "vpn-dns-check.test", unavailable);
            return true;
        } catch (IllegalStateException error) {
            emit(error.getMessage());
            return false;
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

    /** The fixture accepts only named test destinations and echoes a fresh challenge. */
    private boolean checkLocalRoute(String host, String route, boolean fake) {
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
                String prefix = fake ? "handover.example.org:8443:" : "";
                byte[] expected = (peer + ":" + prefix + challenge).getBytes(StandardCharsets.US_ASCII);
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

    private static String fixtureAddress(InetAddress address) {
        byte[] ip = address.getAddress();
        if (ip.length != 4 || (ip[0] & 255) != 198 || ip[1] != 18 ||
                (ip[2] == 0 && ((ip[3] & 255) <= 2 || (ip[3] & 255) == 244))) {
            throw new IllegalArgumentException("Expected a lease in the fixture's Fake-IP pool");
        }
        return address.getHostAddress();
    }

    private String checkFakeIp(String previous) {
        // Dial the old address *before* sending DNS. A fresh allocation must
        // never conceal loss of a live mapping during a network change.
        if (!previous.equals("new")) {
            InetAddress old = Os.inet_pton(OsConstants.AF_INET, previous);
            if (old == null || !checkLocalRoute(fixtureAddress(old), "rule", true)) {
                throw new IllegalStateException("Previous lease no longer routes to its original domain");
            }
            emit("RETAINED address=" + previous + " OK");
        }
        String current = fixtureAddress(queryAddress("198.18.0.2", false, "handover.example.org", false));
        String tcp = fixtureAddress(queryAddress("198.18.0.2", true, "handover.example.org", false));
        if (!current.equals(tcp) || (!previous.equals("new") && !previous.equals(current)) ||
                !checkLocalRoute(current, "rule", true)) {
            throw new IllegalStateException("Fake-IP lease or peer changed");
        }
        emit("FAKE-IP address=" + current + " domain=handover.example.org OK");
        return current;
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
            String fakeIp = options.getString("fakeIp");
            boolean dnsBoundary = Boolean.parseBoolean(options.getString("dnsBoundary"));
            String discovery = options.getString("lanDiscovery");
            if (localRoute == null && !dnsBoundary && discovery == null) {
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
                if (discovery != null) {
                    checkLanDiscovery(discovery);
                    requireVpn();
                    continue;
                }
                if (dnsBoundary) {
                    for (String server : new String[] {"10.0.2.2", "fd00::53"}) {
                        for (boolean tcp : new boolean[] {false, true}) {
                            if (!checkDnsBoundary(server, tcp, false)) failed++;
                            if (!checkDnsBoundary(server, tcp, true)) failed++;
                        }
                    }
                    String nonce = options.getString("guardNonce");
                    if (nonce != null) {
                        int control = Integer.parseInt(options.getString("guardPort"));
                        for (boolean tcp : new boolean[] {false, true}) {
                            if (!sendMarker(control, tcp, nonce)) failed++;
                            if (!sendMarker(853, tcp, nonce)) failed++;
                        }
                    }
                    requireVpn();
                    continue;
                }
                if (localRoute != null) {
                    if (fakeIp != null) fakeIp = checkFakeIp(fakeIp);
                    for (String host : new String[] {"192.0.2.7", "2001:db8::7", "198.51.100.77"}) {
                        if (!checkLocalRoute(host, localRoute, false)) failed++;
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
