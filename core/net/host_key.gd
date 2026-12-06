class_name HostKey
extends RefCounted
## The DM's encryption key and self-signed certificate, made on the DM's own PC the first time they host
## (about 0.4 s) and loaded from the user folder after that (a few ms). No certificate authority or outside
## service is involved (ADR 0007).
##
## What it buys: nobody between a friend and the DM can read the traffic. What it doesn't: friends don't
## check the certificate (a join code has no room for a fingerprint), so someone who controls the network
## path could still pose as the DM. The join secret is what keeps strangers from joining.
##
## Nothing is cached in static variables: resources held there outlive the scene tree and show up as
## leaks at exit (docs/adr/0006-no-self-type-checks.md).

const KEY_FILE := "host/host.key"
const CERT_FILE := "host/host.crt"


## Options for EnetTransport.listen(). Loads the saved key, or makes and saves a new one.
static func server_options() -> TLSOptions:
	var key_path := AppPaths.root() + KEY_FILE
	var cert_path := AppPaths.root() + CERT_FILE
	if has_saved_key():
		var k := CryptoKey.new()
		var c := X509Certificate.new()
		if k.load(key_path) == OK and c.load(cert_path) == OK:
			return TLSOptions.server(k, c)
	var crypto := Crypto.new()
	var key := crypto.generate_rsa(2048)
	var cert := crypto.generate_self_signed_certificate(key, "CN=%s,O=Lantern" % EnetTransport.TLS_NAME)
	DirAccess.make_dir_recursive_absolute(key_path.get_base_dir())
	if key.save(key_path) != OK or cert.save(cert_path) != OK:
		push_warning("Couldn't save the hosting key; a new one will be made next time.")
	return TLSOptions.server(key, cert)


static func has_saved_key() -> bool:
	return FileAccess.file_exists(AppPaths.root() + KEY_FILE) and FileAccess.file_exists(AppPaths.root() + CERT_FILE)
