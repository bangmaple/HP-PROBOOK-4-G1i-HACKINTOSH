# AirDrop protocol on iOS 26 / macOS 26 (Tahoe), as of 2026-12-15

Scope: discovery, authentication/pairing (including the 26.2 "AirDrop code"), and transfer. The focus is what a Mac must do for an iPhone to list it, and the code flow.

Roles matter. The **sender** emits BLE adverts and browses. The **receiver** listens, brings up AWDL, publishes `_airdrop._tcp` and serves HTTPS. For "iPhone lists the Mac", the iPhone is the sender and the Mac is the receiver. For "Mac lists the iPhone", the roles swap.

## Discovery: BLE advertisements, Everyone vs Contacts Only, Apple Account requirement

### Takeaway
The sender broadcasts an Apple Continuity type 0x05 ("AirDrop") BLE advert. It carries up to four 2-byte truncated SHA-256 hashes of the sender's Apple Account contact identifiers. A receiver in Everyone mode activates AWDL on any such advert. A receiver in Contacts Only activates AWDL only on a hash match. For an iPhone to list a Mac, the Mac mainly has to receive and act on the iPhone's advert: wake AWDL, publish `_airdrop._tcp`, answer `/Discover`. Emitting BLE matters for the opposite direction (Mac as sender). The Platform Security guide ties the AirDrop identity (RSA key, identity hashes) to iCloud/Apple Account sign-in. Without it a device can only make "unauthenticated" connections, which in practice requires the peer to be in Everyone mode. From 26.2, that path also requires an AirDrop code for non-contacts.

### Cited Findings
- Protocol flow (USENIX Sec '19), in order:
  - (1a) The sender emits BLE advertisements with hashed contact identifiers, and the receiver scans regularly.
  - (1b) In contacts-only mode the receiver compares the hashes with its address book. On at least one match, or always in everyone mode, the receiver activates its AWDL interface.
  - (1c) The sender looks for AirDrop service instances via mDNS/DNS-SD over AWDL.
  - (2) For each service found, the sender runs an HTTPS `POST /Discover` handshake.
  - (3) After the user picks a receiver, the sender sends `/Ask` (metadata and thumbnail) and then `/Upload`.
  — [Stute et al., "A Billion Open Interfaces for Eve and Mallory", USENIX Security 2019](https://www.usenix.org/system/files/sec19-stute.pdf)
- BLE advert format (Fig. 4 of the same paper):
  - Flags AD (len 2, type 0x01, flags 0x1b).
  - Manufacturer-specific AD (len 23, type 0xff, Apple company ID 0x004c, written as 0x4c00 little-endian), subtype **0x05**, length 18.
  - Zero bytes, then 0x01, then Contact Identifier hashes 1 to 4, then 0x00.
  - Sent as ADV_NONCONN_IND (non-connectable undirected).
  - Each hash is the first 2 bytes of the SHA-256 of a sender contact identifier. Unused slots are zero. — [Stute et al. 2019](https://www.usenix.org/system/files/sec19-stute.pdf)
- "Devices in everyone mode will enable AWDL immediately after receiving any AirDrop BLE advertisement". Contacts-only targets can be woken by brute-forcing the 2-byte hashes. — [Stute et al. 2019](https://www.usenix.org/system/files/sec19-stute.pdf)
- Apple devices start their AWDL interface and AirDrop server only after receiving a custom BLE advertisement. OpenDrop notes that Apple receivers "may not be discovered" via BLE-triggered wake-up even when set to Everyone. — [OpenDrop README](https://cdn.jsdelivr.net/gh/seemoo-lab/opendrop@master/README.md)
- Devices need to be unlocked to be discovered (as of 2019). — [Stute et al. 2019](https://www.usenix.org/system/files/sec19-stute.pdf)
- Apple identity, discovery and verification (Apple Platform Security):
  - Signing in to iCloud stores a 2048-bit RSA identity on the device.
  - Turning AirDrop on creates a short identity hash from the Apple Account's emails and phone numbers.
  - The sender broadcasts the short hash over BLE. In Contacts Only, a device responds only on a contact match. In Everyone, it responds regardless.
  - The sender then sends a long identity hash over peer-to-peer Wi-Fi.
  - Unverified devices appear under "Other People" with a silhouette and the device name.
  - AirDrop defaults to Contacts Only. — [Apple Platform Security: AirDrop security](https://support.apple.com/guide/security/sec2261183f4/web)
- Visibility modes are Receiving Off, Contacts Only (requires Apple ID chain verification) and Everyone for 10 Minutes. On iOS, Everyone reverts to Contacts Only after 10 minutes. The paper says this does not apply to macOS. — [Protocol Prying, arXiv 2606.26967 (tested macOS 26.3 / iOS 26.3)](https://arxiv.org/html/2606.26967v1)
- The 10-minute auto-revert of Everyone arrived in iOS 16.2. Before that, Everyone stayed on indefinitely. — [MacRumors iOS 17 AirDrop guide / press coverage](https://www.macrumors.com/guide/ios-17-airdrop)
- Contacts Only needs the sender in the recipient's contacts, with the sender's Apple Account email or phone number on the card. Being signed in to the same Apple Account auto-accepts items between your own devices. — [Apple Support 102538](https://support.apple.com/en-us/102538)
- Discoverability only applies on the receiver side. A sender sees all discoverable receivers, authenticated or not. — [Stute et al. 2019](https://www.usenix.org/system/files/sec19-stute.pdf)

### Inferences
- For the hackintosh-to-iPhone case:
  - iPhone listing the Mac depends on the Mac's Bluetooth controller receiving type-0x05 adverts and sharingd reacting. sharingd must bring up `awdl0` and publish `_airdrop._tcp` on it.
  - If the Mac is not signed into an Apple Account, or its record data and certs are unavailable, it can only appear as an unauthenticated "Other People" device to a non-contact iPhone sender.
  - The Mac must be set to Everyone, because Contacts Only on the Mac rejects unauthenticated senders.
- The Mac must emit type-0x05 adverts mainly when it is the sender (Mac to iPhone). The iPhone in Contacts Only wakes AWDL only if a hash matches its contacts, which requires the Mac to be signed in with an identifier stored in the iPhone's contacts. In Everyone for 10 Minutes, any advert suffices.

### Gaps
- I found no public byte-level documentation of any iOS 17/18/26 changes to the type-0x05 advert. The 2019 layout is the latest published, and it is unverified whether fields changed.
- No authoritative source states that the Everyone mode on a Mac works with no Apple Account signed in on iOS 26. That conclusion is inferred from the unauthenticated-connection behavior described in 2019.

## Bonjour over AWDL: `_airdrop._tcp` publication and service TLVs

### Takeaway
The receiver advertises `_airdrop._tcp.local.`, with an instance name such as `1fa518393a98`, an SRV record for `<host>.local:8770` and an AAAA record for the fe80:: address on awdl0. It also publishes a TXT record of about 25 keys, including a flags bitmask. On Apple devices, these DNS-SD records are carried inside AWDL action frames by mDNSResponder's D2D layer, not only as multicast mDNS packets. I found no public source fully documenting the service-response TLV encoding or what makes a peer re-read services.

### Cited Findings
- Example records from the 2019 paper: `PTR` → instance `1fa518393a98`, `SRV` → `Janes-iPhone.local:8770`, `AAAA` → `fe80::90b6:7ff:fecc:46`. — [Stute et al. 2019](https://www.usenix.org/system/files/sec19-stute.pdf)
- In current macOS 26 / iOS 26, the service is `_airdrop._tcp.local.` over AWDL with about 25 TXT keys. The flags bitmask (e.g. 0x3FB) signals capabilities: DVZip, pipelined uploads, mixed content, URL sharing, contact resolution and BLE support. The paper names SupportsUPP as bit 0xb. — [Protocol Prying, arXiv 2606.26967](https://arxiv.org/html/2606.26967v1)
- Apple devices transmit their hostname in AWDL action frames as well as in mDNS responses during service discovery. AirDrop's UI uses the device name from the HTTPS handshake, not the mDNS hostname. — [Stute et al. 2019](https://www.usenix.org/system/files/sec19-stute.pdf)
- mDNSResponder contains a D2D layer (`mDNSMacOSX/D2D.c`) with AWDL and Wi-Fi Aware transport types for publishing and browsing over device-to-device links. — [mDNSResponder D2D.c mirror](https://third-party-mirror.googlesource.com/mDNSResponder/+/d5029b5dff8aa59d1fc07ed796e994106ef58dee/mDNSMacOSX/D2D.c)
- Wireshark's AWDL dissector has DNS fields for compressed domain/label and PTR. This indicates service records travel in AWDL frames with DNS-style compression. — [Wireshark awdl_data field reference](https://www.wireshark.org/docs/dfref/a/awdl_data.html)
- AWDL was analyzed in detail, with a Wireshark dissector published, in Stute, Kreitschmann and Hollick, "One Billion Apples' Secret Sauce" (MobiCom '18). — [arXiv 1808.03156](https://arxiv.org/abs/1808.03156v1)

### Inferences
- A hackintosh AWDL driver must pass D2D service publications from mDNSResponder into AWDL action frames, and pass received ones back up. Otherwise the iPhone will not see `_airdrop._tcp` even if `awdl0` is up and pingable.
- Plain multicast mDNS on awdl0 alone may be insufficient. A Mac whose service records never reach the TLVs would show "AWDL up, no AirDrop peer".

### Gaps
- No source found on the exact AWDL service-request/response TLV layout, or on what triggers an iPhone to re-query or refresh a peer's services (for example sequence numbers or a TTL). The MobiCom '18 paper and the Wireshark `packet-awdl.c` source are the places to check.

## iOS/macOS 26.2 "AirDrop code" (PIN pairing for non-contacts)

### Takeaway
From iOS, iPadOS and macOS 26.2, a sender who is not in the receiver's contacts must complete an AirDrop code exchange. The receiver's device shows a 6-digit code, and the sender types it in. A successful exchange adds the sender to an "Other Known" list for 30 days, during which they can send even to a Contacts Only receiver. The code step cannot be disabled. The cryptographic protocol (SPAKE2+, Rapport/rapportd, a Bonjour pairing service, TemporaryIdentities) has no public reverse engineering that I could find. One unverified Apple Community post says that when a device supports PIN pairing, it discards the classic AirDrop announcement and looks for the peer only through Rapport.

### Cited Findings
- Apple Support says: "With iOS 26.2, iPadOS 26.2, macOS 26.2, or later, if someone tries to send you an item with AirDrop and they're not in your contacts, they must use an AirDrop code."
  - The code appears on the receiver after they accept, and the receiver shares it with the sender, who enters it.
  - Sharing then continues for 30 days without a new code. The receiver can end it early with Forget This Person in the Other Known list.
  - On Mac, the prompt is Get AirDrop Code. — [Apple Support 102538](https://support.apple.com/en-us/102538)
- Apple's release notes describe the feature as "providing a code on the receiver's device that the sender must enter to complete the transfer". After the exchange, "You will automatically appear for 30 days to people you have shared a one-time code with". It is managed in Settings > General > AirDrop. — [9to5Mac, iOS 26.2 AirDrop codes](https://9to5mac.com/2025/12/12/ios-26-2-adds-new-airdrop-codes-feature-heres-how-it-works/)
- Conditions and behavior reported by Six Colors:
  - Both parties are on 26.2.
  - The recipient is set to Everyone (Mac) or Everyone for 10 Minutes (iPhone/iPad).
  - The sender is not in the recipient's contacts under the identity used for AirDrop.
  - The code is six digits and shows the sender's name. The Mac can generate it from a notification.
  - "You cannot disable the use of an AirDrop code."
  - The author reports a cross-device asymmetry: Mac to iPhone code acceptance worked, but not the other way, which he suspects is a bug. — [Six Colors](https://sixcolors.com/post/2025/12/airdrop-codes-allow-temporary-persistent-contact/)
- In iDownloadBlog's testing, the same person's iPhone, iPad and Mac each produced a separate code verification and a separate Other Known entry. This suggests pairing is per-device identity. — [iDownloadBlog](https://www.idownloadblog.com/2026/01/13/airdrop-contacts-iphone/)
- Unverified forum snippet (search result only; the page redirected and could not be fetched): an iPad log showed it discarding a Mac's classic AirDrop announcement "because the device supports PIN pairing", then looking for the Mac only through Rapport. Restarting the Mac reportedly fixed it. — [Apple Community thread 256306397](https://discussions.apple.com/thread/256306397) (unverified)
- A user-posted Apple Community thread claims that macOS 26.2.1 contains an AirDrop fix. This was not confirmed against Apple's release notes. — [Apple Community 256139399](https://discussions.apple.com/thread/256139399)
- The most comprehensive recent reverse engineering of AirDrop (Protocol Prying, tested on macOS 26.3 / iOS 26.3) does not cover rapportd, PIN pairing, SPAKE2 or temporary identities. Its limitations section lists parts of sharingd as future work. — [arXiv 2606.26967](https://arxiv.org/html/2606.26967v1)

### Inferences
- The code exchange is a second phase on top of classic discovery. The pin pairing runs over a separate Rapport/companion-link-style channel, not the 2019 `/Discover`-`/Ask` HTTPS path. Evidence for this: the forum log, the per-device entries, and the existing Rapport PIN pairing used by other Apple features.
- A log line such as "Pin Pairing resolve -- no endpoints returned" most plausibly means that the device holding the code tried to resolve the peer through that pairing/Rapport discovery path (Bonjour or AWDL browse for the peer's pairing service) and got zero endpoints back. Possible causes on a hackintosh:
  - The peer's pairing service is not reaching the other side over AWDL/D2D.
  - rapportd on the Mac has no usable identity because it is not signed in, or its keychain/IDS identity is broken.
  - BLE or rapport adverts from the Mac are not received.
  - This is an inference only; the exact meaning of that string is not documented anywhere I found.
- If the iPhone shows the code entry and then hangs at "authenticating", the likely stuck point is that second-phase channel, not classic AirDrop discovery, which evidently worked because the code prompt appeared.

### Gaps
- No primary source found on the AirDrop code cryptography (SPAKE2+ or other PAKE), the Bonjour service type used, the daemons involved (rapportd RPPairing vs sharingd), TemporaryIdentities storage, or the exact semantics of "Pin Pairing resolve -- no endpoints returned".
- Whether an Apple Account sign-in on the Mac is required for the code flow is not documented.
- Code length "six digits" comes only from Six Colors. Apple pages do not state it.

## Transfer: HTTPS/TLS over AWDL, ports, certificates, validation records, no-iCloud behavior

### Takeaway
After discovery, the sender opens TLS (1.2/1.3) to TCP **8770** on the receiver's IPv6 link-local address on awdl0. It then sends HTTP/1.1 POSTs with binary-plist bodies: `/Discover`, `/Ask`, then `/Upload` with a DVZip/gzip CPIO archive. Authentication relies on Apple-signed device certificates (`com.apple.idms.appleid.prd.<UUID>`) and Apple-signed "Apple ID Validation Record" sender/receiver record data, both obtained via Apple Account sign-in. Without them the connection is "unauthenticated": the sender shows as an unknown device, and Contacts Only receivers reject it with 401.

### Cited Findings
- Stack in macOS 26 / iOS 26:
  - Link: AWDL/BLE. Network: IPv6 link-local fe80:: on awdl0. Security: TLS 1.2/1.3. Transport: HTTP/1.1.
  - Encoding: bplist00. Compression: DVZip/gzip. Archive: CPIO "newc" (070701) with BOM.
  - Port 8770. Certificates are self-signed with no hostname verification or client certificate (as observed in that paper's setup).
  - Any device in AWDL range can reach the HTTP API regardless of visibility mode.
  - — [Protocol Prying, arXiv 2606.26967](https://arxiv.org/html/2606.26967v1)
- Endpoints: `/Discover`, `/Hello`, `/Ask`, `/Upload`, `/Exchange`, `/SharedIdentity`, `/Error`.
  - Discover returns StatusCode 100 (Everyone), 200 (contact matched) or 401 (Contacts Only, no match).
  - Ask shows the consent prompt and waits up to 15 s.
  - Upload must share the Ask's TLS session.
  - Discover keys include SenderComputerName, SenderModelName, SenderRecordData, SenderID and TransferVersion.
  - SenderRecordData is a DER-encoded Apple ID certificate chain, verified via SFAppleIDVerifyCertificateChain / SDAppleIDAuthenticateCertificateChainSync.
  - — [Protocol Prying](https://arxiv.org/html/2606.26967v1)
- Certificate chain: Apple Root CA → Apple Application Integration CA / Integration 2 CA → the device cert `com.apple.idms.appleid.prd.<UUID>`, issued at Apple ID login, and the "Apple ID Validation Record" signing cert.
  - Record data RD = (UUID, SHA2(c1)…SHA2(cn)) is signed by Apple and fetched once.
  - The verifier checks that the UUID matches the TLS cert.
  - AirDrop "transparently treats a connection as unauthenticated" if a peer lacks an Apple-signed TLS cert or valid record data, for example with a self-signed cert and no record data.
  - — [Stute et al. 2019](https://www.usenix.org/system/files/sec19-stute.pdf)
- After recipient selection, the devices open TLS, exchange iCloud identity certificates, check them against Contacts, and the recipient accepts or declines. — [Apple Platform Security](https://support.apple.com/guide/security/sec2261183f4/web)
- OpenDrop supports contacts-only receivers only by using AirDrop keys and certificates extracted from a macOS keychain. It does not verify the Apple root chain or validation record. — [OpenDrop README](https://cdn.jsdelivr.net/gh/seemoo-lab/opendrop@master/README.md)
- iOS 17 (17.1) added completing large AirDrop transfers over the internet (iCloud) when out of range. Both users must be signed into iCloud. iOS 17 also added NameDrop. — [MacRumors iOS 17 AirDrop](https://www.macrumors.com/guide/ios-17-airdrop)

### Inferences
- A Mac without an Apple Account has no `com.apple.idms.appleid.prd` cert or validation record. It can still transfer to an iPhone in Everyone for 10 Minutes, as an unauthenticated peer, subject to the 26.2 code requirement for non-contacts.
- Signing the Mac into an Apple Account whose email or phone is in the iPhone's contacts lets it use the authenticated Contacts Only path. Using the same Apple Account on both devices gives auto-accept and avoids the code flow entirely. This is the most robust test path for a hackintosh.

### Gaps
- No source found on whether TLS certificate handling or record data changed in iOS 26 for code-paired "Other Known" contacts. These may use a different identity, such as a temporary/shared identity via `/SharedIdentity`, but this is unconfirmed.

## Changes by version (summary for the writer)
- iOS 16.2: Everyone becomes Everyone for 10 Minutes on iPhone. — [MacRumors](https://www.macrumors.com/guide/ios-17-airdrop)
- iOS 17 / 17.1: NameDrop; transfers can continue over the internet when signed into iCloud. — [MacRumors](https://www.macrumors.com/guide/ios-17-airdrop)
- iOS 18: no documented protocol-level change found (gap).
- iOS/iPadOS/macOS 26.2: AirDrop codes are mandatory for non-contacts, with a 30-day Other Known list and Manage Known AirDrop Contacts. — [Apple Support 102538](https://support.apple.com/en-us/102538); [Six Colors](https://sixcolors.com/post/2025/12/airdrop-codes-allow-temporary-persistent-contact/)
- macOS 26.3 / iOS 26.3: 7-layer stack and 7 endpoints documented; three pre-auth sharingd bugs reported. — [arXiv 2606.26967](https://arxiv.org/html/2606.26967v1)
