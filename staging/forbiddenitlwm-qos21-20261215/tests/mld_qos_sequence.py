"""qos21 -itlmldqos: the driver's ADDBA / queue / command sequence on MLD firmware, checked against the iwlmld model.

iwlmld (Linux drivers/net/wireless/intel/iwlwifi/mld): TX_AMPDU_SETUP_IN_HW for every device; ampdu_action handles
only RX_START/RX_STOP and WARNs on any TX action; data is QoS on a per-TID queue made with SCD_QUEUE_CONFIG
(sta mask, tid); no rate in the TX command for data. This test reads the driver source (no firmware, no macOS).
"""
from pathlib import Path
import re, sys

root = Path(__file__).resolve().parents[1]
src = (root / "itlwm/hal_iwx/ItlIwx.cpp").read_text()
out = (root / "itl80211/openbsd/net80211/ieee80211_output.c").read_text()


def body(start):
    i = src.index(start)
    o = src.index("{", i)
    d, e = 1, o + 1
    while d:
        d += (src[e] == "{") - (src[e] == "}")
        e += 1
    return src[o:e]


fail = []
def check(cond, what):
    if not cond:
        fail.append(what)

# 1. The host never accepts a TX block ack session on MLD firmware (iwlmld: no host TX ampdu action at all).
start = body("iwx_ampdu_tx_start(struct ieee80211com *ic, struct ieee80211_node *ni, uint8_t tid)")
mld = start[start.index("if (that->iwx_use_mld_api(sc)) {"):]
mld = mld[:mld.index("return ENOSPC;") + len("return ENOSPC;")]
check("return 0" not in mld and "itlMldTxAgg" not in mld, "MLD branch of iwx_ampdu_tx_start must always refuse")

# 2. net80211: the encapsulation decision comes from ItlQosGuard::encap (unit-tested), and the host ADDBA trigger only
#    when it says so.
check("ItlQosGuard::encap(" in out and "if (qe.hostAddba)" in out and "ieee80211_node_trigger_addba_req(ni, tid);" in out,
      "ieee80211_encap must use ItlQosGuard::encap")
check(out.count("ieee80211_node_trigger_addba_req(") == 1, "exactly one host ADDBA trigger in ieee80211_output.c")

# 3. Start: only with the flag, station mode, every data TID queue made (no QoS frame on the management TID queue),
#    host ADDBA off, then the guard timer.
qs = body("static void itlQosStart(struct iwx_softc *sc, uint32_t allocated)")
check(qs.index("ic->ic_mld_qos = 0;") < qs.index("if (!itlMldQos"), "itlQosStart clears ic_mld_qos first")
check("(allocated & 0xff) != 0xff" in qs, "itlQosStart requires all 8 data TID queues")
check(qs.index("ic->ic_no_host_addba = 1;") < qs.index("ic->ic_mld_qos = 1;"), "host ADDBA off before QoS on")
check("timeout_add_msec(&itlQosTimer, 1000)" in qs, "guard timer armed")
run = src[src.index("itlQosStart(sc, allocated);") - 400: src.index("itlQosStart(sc, allocated);")]
check("ItlwmMldDataQueues" in run, "itlQosStart is called after the run path's per-TID queue allocation")

# 4. Trip: QoS off BEFORE anything else (next frame plain), flush only data TIDs, DELBA as originator per used TID.
to = body("static void itlQosTimeout(void *arg)")
trip = to[to.index("if (r == ItlQosGuard::kKeep)"):]
check(trip.index("ic->ic_mld_qos = 0;") < trip.index("iwx_flush_sta_tids"), "QoS off before the flush")
check("itlQosTidMask & 0xff" in trip, "flush/DELBA limited to data TIDs used")
check(re.search(r"ieee80211_delba_request\(ic, ic->ic_bss, IEEE80211_REASON_UNSPECIFIED, 1, ", trip) is not None,
      "DELBA as originator (dir 1)")
check("ic->ic_state != IEEE80211_S_RUN" in to and "ItlQosGuard::stopAssociation" in to,
      "leaving RUN stops the guard and the QoS path")

# 5. Data to the router on MLD firmware: QoS on the TID's queue only after the port is valid; firmware rate (no
#    CMD_RATE) for unicast data on an HT/VHT node.
tx = src[src.index("Put QoS frames on the data queue which maps to their TID."):]
tx = tx[:4000]
check("ni->ni_port_valid" in tx and "sc->sc_tid_data[tid].qid" in tx, "per-TID queue selection gated on port valid")
fill = body("iwx_tx_fill_cmd(struct iwx_softc *sc, struct iwx_node *in,")
ht = fill[fill.index("} else if (ni->ni_flags & IEEE80211_NODE_HT) {"):]
ht = ht[:ht.index("} else {")]
check("IWX_TX_FLAGS_CMD_RATE" not in ht, "no fixed rate for HT/VHT unicast data (firmware TLC, as iwlmld)")

# 6. Default: nothing changes without -itlmldqos.
check('PE_parse_boot_argn("-itlmldqos"' in src and "static bool itlMldQos;" in src, "flag parsed")
check(src.count("ic->ic_mld_qos = 1;") == 1 and src.count("ic->ic_no_host_addba = 1;") == 1,
      "QoS path and no-host-ADDBA set in one place only")

if fail:
    print("FAIL:\n  " + "\n  ".join(fail))
    sys.exit(1)
print("MLD QoS uplink sequence (no host TX BA, encap, start gate, trip order, queue/rate rules, default off): passed")
