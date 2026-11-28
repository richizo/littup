// SSH connection over dartssh2.
// Supports direct SSH and Tailscale (same transport; Tailscale uses
// a tailnet IP / MagicDNS name as the SSH host). Moshi has no VPN
// integration either — Tailscale is just the Host field.
//
// dartssh2 accepts ALL host keys if onVerifyHostKey is null. Littup
// REQUIRES pinning: store {host:port, keyType, SHA256 fingerprint}
// in integrity-protected storage (flutter_secure_storage); on mismatch
// abort BEFORE identities/onPasswordRequest are used. No
// disableHostkeyVerification flag. TOFU on first connect, prompt on change.

class SshHost {
  final String hostname;
  final int port;
  final String username;
  final String? identityFile; // path to private key on device

  const SshHost({
    required this.hostname,
    this.port = 22,
    required this.username,
    this.identityFile,
  });
}

// PTY/reconnect policy:
// - handshake timeout 15s, keepalive interval 15s, resize debounce 200ms
// - exponential backoff base 1s, cap 30s, jitter 500ms
// - on reconnect: re-attach same Herdr session, TERM=xterm-256color
// - detach (C-b q) != disconnect semantics

// TODO(ember): implement with dartssh2 SSHClient.connect.
// - handshake timeout + keepalive
// - verify host key (see pinning note above)
// - open PTY channel (xterm-256color, initial cols/rows from xterm)
// - expose stdout/stderr streams + resize
