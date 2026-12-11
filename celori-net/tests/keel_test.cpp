// E10 part 3 (N3.1): the commit ledger (net/keel_ledger.cpp), natively under ASan+UBSan and in the guest; the gate compares the KEEL_HASH lines.
//   A  the codec: every message round-trips; every truncation, an added byte, every single flipped bit, a wrong key, a bad magic, type, count or result are refused; the largest batch and its ACK fit one datagram
//   B  the ledger: a want is sent once, an ACK settles it, the same want again sends nothing, a changed want is sent again
//   C  resend: an unanswered batch waits resend_ticks and is then sent again
//   D  order: an ACK for an older batch never overwrites a newer one's
//   E  Keel's answers: a bound refusal becomes a Correction with Keel's number; an unknown item is never asked again; an unavailable Keel is asked again later and never counted as committed
//   F  foreign and damaged ACKs change nothing
//   G  many entries: split into datagrams within the limits, at most max_batches_per_tick a tick, all settled in the end
//   H  prune: settled absent accounts are forgotten, unsettled ones are kept
//   J  a delayed older batch never undoes a newer one; a batch from before the world's start is dropped; sequence numbers rise and follow the clock
//   I  a seeded run over a lossy, duplicating, reordering link to a model of the world process (absolute totals, a bound, outages): the model ends equal to what the game wants
#include <algorithm>
#include <cstdio>
#include <cstring>
#include <deque>
#include <map>
#include <set>
#include <vector>

#include "../src/net/keel_ledger.hpp"
#include "monocypher.h"

using namespace celori::net;
using namespace celori::net::keel;

static int g_checks = 0, g_failed = 0;
#define CHECK(cond, ...) do { g_checks++; if (!(cond)) { g_failed++; std::printf("FAIL %s:%d  %s   ", __FILE__, __LINE__, #cond); std::printf(__VA_ARGS__); std::printf("\n"); } } while (0)

namespace {
uint64_t g_hash = 1469598103934665603ull;
void mixv(uint64_t v) { for (int i = 0; i < 8; i++) { g_hash ^= (v >> (8 * i)) & 0xff; g_hash *= 1099511628211ull; } }
uint32_t rng_state = 987654321;
uint32_t rnd() { rng_state ^= rng_state << 13; rng_state ^= rng_state >> 17; rng_state ^= rng_state << 5; return rng_state; }
Key key_of(uint8_t seed) { Key k{}; for (size_t i = 0; i < k.size(); i++) k[i] = uint8_t(seed * 31 + i); return k; }
const Key K = key_of(1);
// A datagram body (without its tag) sealed with the right key, to test what the structure checks alone refuse.
std::vector<uint8_t> sealed(std::vector<uint8_t> body) { uint8_t tag[kTag]; crypto_blake2b_keyed(tag, kTag, K.data(), K.size(), body.data(), body.size()); body.insert(body.end(), tag, tag + kTag); return body; }
constexpr uint32_t kServer = 7;

// The ledger's clock for the tests: wall-clock microseconds from a tick (16.7 ms a tick), well after the world's start.
static uint32_t kv(std::map<std::pair<uint32_t, uint16_t>, uint32_t>& m, uint32_t a, uint16_t i) { return m[std::make_pair(a, i)]; }
static std::vector<std::vector<uint8_t>> due_(celori::net::keel::Ledger& l, uint64_t tick) { return l.due(tick, 1000000000ull + tick * 16667); }

// The world process, as a model: absolute totals, a bound per item, an outage switch. Applying a batch twice is applying the same state (nothing remembers sequence numbers).
struct World {
    uint32_t bound = 1000000; bool down = false; uint16_t items = 6;
    uint64_t floor = 0;                                              // refuse any batch older than this (the world process's start)
    std::map<std::pair<uint32_t, uint16_t>, uint64_t> last_seq;      // the newest batch applied per entry: an older one is not applied
    uint64_t dropped_old = 0, superseded = 0;
    std::map<std::pair<uint32_t, uint16_t>, uint32_t> keel;
    std::set<std::pair<uint32_t, uint16_t>> ever;            // every total that was ever applied (account, item, total), to show nothing foreign was invented
    std::set<std::tuple<uint32_t, uint16_t, uint32_t>> applied;
    std::vector<uint8_t> answer(const std::vector<uint8_t>& datagram) {
        uint32_t server; uint64_t seq; std::vector<Entry> in;
        if (!decode_batch(K, datagram.data(), datagram.size(), &server, &seq, &in)) return {};
        if (seq < floor) { dropped_old++; return {}; }
        std::vector<Answer> out;
        for (const Entry& e : in) {
            Answer a; a.account = e.account; a.item = e.item;
            if (down) { a.result = Result::Unavailable; a.total = 0; }
            else if (e.item >= items) { a.result = Result::UnknownItem; a.total = 0; }
            else if (last_seq.count({e.account, e.item}) && seq < last_seq[{e.account, e.item}]) { a.result = Result::Superseded; a.total = keel[{e.account, e.item}]; superseded++; }
            else {
                last_seq[{e.account, e.item}] = seq;
                uint32_t& cur = keel[{e.account, e.item}];
                if (e.total > bound) { a.result = Result::Bound; a.total = cur; }
                else { cur = e.total; applied.insert({e.account, e.item, e.total}); a.result = Result::Ok; a.total = cur; }
            }
            out.push_back(a);
        }
        return encode_ack(K, server, seq, out);
    }
};
}  // namespace

static void scenario_a() {
    std::vector<Entry> es = {{1, 0, 5}, {2, 3, 4000000000u}, {0xffffffffu, 65535, 0}};
    const std::vector<uint8_t> b = encode_batch(K, kServer, 0x1122334455667788ull, es);
    uint32_t server = 0; uint64_t seq = 0; std::vector<Entry> got;
    CHECK(decode_batch(K, b.data(), b.size(), &server, &seq, &got), "a batch decodes");
    CHECK(server == kServer && seq == 0x1122334455667788ull && got.size() == 3 && got[1].total == 4000000000u && got[2].account == 0xffffffffu && got[2].item == 65535, "the batch round-trips");
    CHECK(b.size() == kHeader + 3 * kBatchEntry + kTag, "the batch size is exact: %zu", b.size());
    std::vector<Answer> as = {{1, 0, Result::Ok, 5}, {2, 3, Result::Bound, 9}, {3, 1, Result::UnknownItem, 0}, {4, 2, Result::Unavailable, 0}};
    const std::vector<uint8_t> a = encode_ack(K, kServer, 99, as);
    std::vector<Answer> back;
    CHECK(decode_ack(K, a.data(), a.size(), &server, &seq, &back) && seq == 99 && back.size() == 4 && back[1].result == Result::Bound && back[1].total == 9 && back[3].result == Result::Unavailable, "an ACK round-trips");
    mixv(b.size()); mixv(a.size()); for (uint8_t c : b) mixv(c); for (uint8_t c : a) mixv(c);
    // every truncation, one added byte, every flipped bit, another key
    int accepted = 0;
    for (size_t n = 0; n < b.size(); n++) if (decode_batch(K, b.data(), n, &server, &seq, &got)) accepted++;
    for (size_t n = 0; n < a.size(); n++) if (decode_ack(K, a.data(), n, &server, &seq, &back)) accepted++;
    CHECK(accepted == 0, "every truncation is refused (%d accepted)", accepted);
    std::vector<uint8_t> plus = b; plus.push_back(0);
    CHECK(!decode_batch(K, plus.data(), plus.size(), &server, &seq, &got), "a byte added is refused");
    accepted = 0;
    for (size_t i = 0; i < b.size() * 8; i++) { std::vector<uint8_t> m = b; m[i / 8] ^= uint8_t(1u << (i % 8)); if (decode_batch(K, m.data(), m.size(), &server, &seq, &got)) accepted++; }
    for (size_t i = 0; i < a.size() * 8; i++) { std::vector<uint8_t> m = a; m[i / 8] ^= uint8_t(1u << (i % 8)); if (decode_ack(K, m.data(), m.size(), &server, &seq, &back)) accepted++; }
    CHECK(accepted == 0, "every single flipped bit is refused (%d accepted)", accepted);
    CHECK(!decode_batch(key_of(2), b.data(), b.size(), &server, &seq, &got) && !decode_ack(key_of(2), a.data(), a.size(), &server, &seq, &back), "another key is refused");
    CHECK(!decode_batch(K, a.data(), a.size(), &server, &seq, &got) && !decode_ack(K, b.data(), b.size(), &server, &seq, &back), "a batch is not an ACK and an ACK is not a batch");
    // sealed with the right key but wrong content: the structure is checked as well as the tag
    std::vector<Entry> none;
    const std::vector<uint8_t> empty = encode_batch(K, kServer, 1, none);
    CHECK(!decode_batch(K, empty.data(), empty.size(), &server, &seq, &got), "a batch with no entries is refused");
    std::vector<Entry> too(kMaxBatchEntries + 1, Entry{1, 0, 1});
    const std::vector<uint8_t> over = encode_batch(K, kServer, 1, too);
    CHECK(!decode_batch(K, over.data(), over.size(), &server, &seq, &got), "a batch over the limit is refused (%zu entries)", too.size());
    std::vector<uint8_t> body(b.begin(), b.end() - long(kTag)); body[3] = '2';
    const std::vector<uint8_t> v2 = sealed(body);
    CHECK(!decode_batch(K, v2.data(), v2.size(), &server, &seq, &got), "another version (with a good tag) is refused");
    CHECK(decode_batch(K, sealed(std::vector<uint8_t>(b.begin(), b.end() - long(kTag))).data(), b.size(), &server, &seq, &got), "the sealing helper makes a good datagram");
    // the largest batch and its ACK fit one datagram
    std::vector<Entry> full(kMaxBatchEntries, Entry{1, 0, 1});
    std::vector<Answer> fulla(kMaxBatchEntries);
    CHECK(encode_batch(K, kServer, 1, full).size() <= kMaxDatagram && encode_ack(K, kServer, 1, fulla).size() <= kMaxDatagram, "the largest batch and its ACK fit one datagram (%zu entries)", kMaxBatchEntries);
    CHECK(kMaxBatchEntries == 105, "the entry limit is 105: %zu", kMaxBatchEntries);
    // a bad result byte in a sealed ACK
    std::vector<uint8_t> abody(a.begin(), a.end() - long(kTag)); abody[kHeader + 6] = 9;
    const std::vector<uint8_t> bad = sealed(abody);
    CHECK(!decode_ack(K, bad.data(), bad.size(), &server, &seq, &back), "a result byte above the known ones (with a good tag) is refused");
    std::vector<uint8_t> type_body(b.begin(), b.end() - long(kTag)); type_body[4] = 9;
    const std::vector<uint8_t> wrong_type = sealed(type_body);
    CHECK(!decode_batch(K, wrong_type.data(), wrong_type.size(), &server, &seq, &got), "another type (with a good tag) is refused");
}

static void scenario_b() {
    Ledger l(kServer, K);
    l.want(10, 0, 3); l.want(10, 1, 4);
    auto d = due_(l, 100);
    CHECK(d.size() == 1, "one batch for two wants: %zu", d.size());
    uint32_t s; uint64_t q; std::vector<Entry> es;
    CHECK(decode_batch(K, d[0].data(), d[0].size(), &s, &q, &es) && es.size() == 2 && s == kServer, "the batch names both");
    CHECK(!l.settled(10) && l.unsettled() == 2, "unanswered: not settled");
    CHECK(due_(l, 101).empty(), "nothing is sent again before the resend time");
    World w;
    std::vector<Correction> cor;
    CHECK(l.on_datagram(w.answer(d[0]).data(), w.answer(d[0]).size(), &cor), "the ACK is taken");
    CHECK(l.settled(10) && l.unsettled() == 0 && cor.empty(), "acknowledged: settled");
    uint32_t t = 0;
    CHECK(l.acked(10, 0, &t) && t == 3 && l.acked(10, 1, &t) && t == 4 && !l.acked(10, 2, &t), "Keel's numbers are kept");
    l.want(10, 0, 3);
    CHECK(due_(l, 200).empty() && l.settled(10), "the same want again sends nothing");
    l.want(10, 0, 8);
    CHECK(!l.settled(10), "a changed want is not settled");
    d = due_(l, 201);
    CHECK(d.size() == 1 && decode_batch(K, d[0].data(), d[0].size(), &s, &q, &es) && es.size() == 1 && es[0].item == 0 && es[0].total == 8, "only the changed entry is sent");
    l.on_datagram(w.answer(d[0]).data(), w.answer(d[0]).size(), &cor);
    CHECK(l.settled(10) && l.acked(10, 0, &t) && t == 8, "settled at the new number");
    CHECK(l.stats().batches == 2 && l.stats().entries == 3 && l.stats().resends == 0, "counted: %llu batches %llu entries", (unsigned long long)l.stats().batches, (unsigned long long)l.stats().entries);
    mixv(l.stats().batches); mixv(l.stats().entries);
}

static void scenario_c() {
    LedgerConfig cfg; cfg.resend_ticks = 30;
    Ledger l(kServer, K, cfg);
    l.want(1, 0, 1);
    CHECK(due_(l, 0).size() == 1, "sent");
    bool early = false; for (uint64_t t = 1; t < 30; t++) if (!due_(l, t).empty()) early = true;
    CHECK(!early, "not sent again before 30 ticks");
    CHECK(due_(l, 30).size() == 1 && l.stats().resends == 1, "sent again at 30 ticks, counted");
    CHECK(due_(l, 31).empty(), "and then waits again");
    // a want that changed while a batch is out goes at once (the old one is useless)
    l.want(1, 0, 2);
    auto d = due_(l, 32);
    uint32_t s; uint64_t q; std::vector<Entry> es;
    CHECK(d.size() == 1 && decode_batch(K, d[0].data(), d[0].size(), &s, &q, &es) && es[0].total == 2, "a changed want does not wait for the old batch's timer");
    CHECK(l.stats().resends == 1, "that is not a resend");
}

static void scenario_d() {
    Ledger l(kServer, K);
    World w;
    std::vector<Correction> cor; uint32_t t = 0;
    l.want(1, 0, 5);
    auto d1 = due_(l, 0);
    l.want(1, 0, 7);
    auto d2 = due_(l, 1);
    CHECK(d1.size() == 1 && d2.size() == 1, "two batches");
    const auto a1 = w.answer(d1[0]); const auto a2 = w.answer(d2[0]);
    l.on_datagram(a2.data(), a2.size(), &cor);
    CHECK(l.settled(1) && l.acked(1, 0, &t) && t == 7, "the newer ACK settles");
    l.on_datagram(a1.data(), a1.size(), &cor);
    CHECK(l.acked(1, 0, &t) && t == 7 && l.stats().stale == 1, "the older ACK arriving late changes nothing (acked %u)", t);
    CHECK(l.settled(1), "still settled");
    // the older ACK first: not settled until the newer one arrives
    World w2;
    Ledger m(kServer, K);
    m.want(1, 0, 5); auto e1 = due_(m, 0); m.want(1, 0, 7); auto e2 = due_(m, 1);
    const auto b1 = w2.answer(e1[0]); const auto b2 = w2.answer(e2[0]);
    m.on_datagram(b1.data(), b1.size(), &cor);
    CHECK(!m.settled(1) && m.acked(1, 0, &t) && t == 5, "the older ACK first: Keel holds 5, the game wants 7: not settled");
    CHECK(due_(m, 2).empty(), "the newer batch is still in flight: no resend");
    m.on_datagram(b2.data(), b2.size(), &cor);
    CHECK(m.settled(1) && m.acked(1, 0, &t) && t == 7, "then settled at 7");
}

static void scenario_e() {
    World w; w.bound = 100;
    LedgerConfig cfg; cfg.resend_ticks = 20;
    Ledger l(kServer, K, cfg);
    std::vector<Correction> cor; uint32_t t = 0;
    l.want(1, 0, 60);
    l.want(1, 1, 150);
    auto d = due_(l, 0);
    const auto a = w.answer(d[0]);
    l.on_datagram(a.data(), a.size(), &cor);
    CHECK(cor.size() == 1 && cor[0].account == 1 && cor[0].item == 1 && cor[0].keel_total == 0, "a total over the bound is a Correction with Keel's number");
    CHECK(l.acked(1, 1, &t) && t == 0 && !l.settled(1), "Keel holds 0 of that item; the game has not yet lowered its number");
    l.want(1, 1, 0);                                      // the game lowers its number to Keel's
    CHECK(l.settled(1), "once the game agrees with Keel it is settled");
    // an unknown item
    l.want(2, 40, 1);
    d = due_(l, 1);
    const auto b = w.answer(d[0]);
    l.on_datagram(b.data(), b.size(), &cor);
    bool again = false; for (uint64_t k = 2; k < 200; k++) if (!due_(l, k).empty()) again = true;
    CHECK(!again && l.stats().unknown_item == 1, "an unknown item is never asked for again");
    CHECK(l.settled(2), "and does not hold the account unsettled");
    // an unavailable Keel
    w.items = 100; w.down = true;
    l.want(3, 0, 5);
    d = due_(l, 300);
    const auto c = w.answer(d[0]);
    l.on_datagram(c.data(), c.size(), &cor);
    CHECK(!l.settled(3) && !l.acked(3, 0, &t), "an unavailable Keel is not a commit");
    CHECK(due_(l, 301).empty() && due_(l, 310).empty(), "not asked again at once");
    d = due_(l, 320);
    CHECK(d.size() == 1, "asked again after the wait");
    w.down = false;
    const auto e = w.answer(d[0]);
    l.on_datagram(e.data(), e.size(), &cor);
    CHECK(l.settled(3) && l.acked(3, 0, &t) && t == 5, "committed when Keel is back");
    mixv(l.stats().bound); mixv(l.stats().unavailable); mixv(l.stats().unknown_item); mixv(l.stats().corrections);
}

static void scenario_f() {
    World w;
    Ledger l(kServer, K);
    std::vector<Correction> cor; uint32_t t = 0;
    l.want(1, 0, 5);
    auto d = due_(l, 0);
    auto ack = w.answer(d[0]);
    std::vector<uint8_t> flipped = ack; flipped[kHeader + 2] ^= 1;
    CHECK(!l.on_datagram(flipped.data(), flipped.size(), &cor) && !l.settled(1), "a damaged ACK is refused and settles nothing");
    const std::vector<Answer> other = {{1, 0, Result::Ok, 5}};
    const auto foreign = encode_ack(K, kServer + 1, 1, other);
    CHECK(!l.on_datagram(foreign.data(), foreign.size(), &cor) && !l.settled(1), "an ACK for another server is refused");
    const auto wrongkey = encode_ack(key_of(9), kServer, 1, other);
    CHECK(!l.on_datagram(wrongkey.data(), wrongkey.size(), &cor), "an ACK under another key is refused");
    const std::vector<Answer> unknown = {{99, 0, Result::Ok, 5}};
    const auto nocell = encode_ack(K, kServer, 1, unknown);
    CHECK(l.on_datagram(nocell.data(), nocell.size(), &cor) && l.cells() == 1, "an ACK for an entry never asked about creates nothing");
    CHECK(l.stats().bad == 3, "three bad datagrams counted: %llu", (unsigned long long)l.stats().bad);
    CHECK(l.on_datagram(ack.data(), ack.size(), &cor) && l.settled(1) && l.acked(1, 0, &t) && t == 5, "the real ACK still works");
    uint8_t junk[40] = {}; CHECK(!l.on_datagram(junk, sizeof junk, &cor) && !l.on_datagram(junk, 0, &cor), "junk and an empty datagram are refused");
}

static void scenario_g() {
    World w; w.items = 6;
    LedgerConfig cfg; cfg.max_batches_per_tick = 2;
    Ledger l(kServer, K, cfg);
    for (uint32_t a = 1; a <= 200; a++) for (uint16_t i = 0; i < 5; i++) l.want(a, i, a * 10 + i);        // 1000 entries
    size_t max_entries = 0, max_bytes = 0, per_tick_max = 0; uint64_t tick = 0, datagrams = 0;
    std::vector<Correction> cor;
    while (l.unsettled() > 0 && tick < 200) {
        auto d = due_(l, tick);
        per_tick_max = std::max(per_tick_max, d.size());
        for (const auto& dg : d) {
            datagrams++;
            max_bytes = std::max(max_bytes, dg.size());
            uint32_t s; uint64_t q; std::vector<Entry> es;
            if (decode_batch(K, dg.data(), dg.size(), &s, &q, &es)) max_entries = std::max(max_entries, es.size());
            const auto a = w.answer(dg); l.on_datagram(a.data(), a.size(), &cor);
        }
        tick++;
    }
    CHECK(l.unsettled() == 0, "all 1000 entries settle");
    CHECK(max_entries <= kMaxBatchEntries && max_entries == kMaxBatchEntries, "full batches of %zu entries", max_entries);
    CHECK(max_bytes <= kMaxDatagram, "no datagram over the limit (%zu bytes)", max_bytes);
    CHECK(per_tick_max <= 2, "at most 2 batches a tick (%zu)", per_tick_max);
    CHECK(datagrams == 10 && tick == 5, "1000 entries in %llu datagrams over %llu ticks", (unsigned long long)datagrams, (unsigned long long)tick);
    bool all = true; for (uint32_t a = 1; a <= 200; a++) for (uint16_t i = 0; i < 5; i++) if (w.keel[{a, i}] != a * 10 + i) all = false;
    CHECK(all, "the world holds every number");
    mixv(datagrams); mixv(tick);
}

static void scenario_h() {
    World w;
    Ledger l(kServer, K);
    std::vector<Correction> cor;
    l.want(1, 0, 1); l.want(2, 0, 2); l.want(3, 0, 3);
    auto d = due_(l, 0);
    const auto a = w.answer(d[0]); l.on_datagram(a.data(), a.size(), &cor);
    l.want(4, 0, 4);                                       // new, unanswered
    l.prune({1});
    CHECK(l.cells() == 2, "accounts 2 and 3 (settled, gone) are forgotten; 1 (present) and 4 (unsettled) are kept: %zu", l.cells());
    CHECK(!l.settled(4), "4 is still owed to Keel");
    l.prune({});
    CHECK(l.cells() == 1, "an absent but unsettled account is kept until Keel answers: %zu", l.cells());
    d = due_(l, 1);
    const auto b = w.answer(d[0]); l.on_datagram(b.data(), b.size(), &cor);
    l.prune({});
    CHECK(l.cells() == 0, "then forgotten");
}

static void scenario_i() {
    // a link with loss, duplication and reordering (a delay of 0..40 ticks), a world with a bound and outages; the game changes its wants over time
    for (int round = 0; round < 3; round++) {
        World w; w.bound = 5000; w.items = 6;
        LedgerConfig cfg; cfg.resend_ticks = 25;
        Ledger l(kServer, K, cfg);
        struct Msg { uint64_t at; std::vector<uint8_t> bytes; bool to_world; };
        std::deque<Msg> link;
        std::map<std::pair<uint32_t, uint16_t>, uint32_t> game;
        auto send = [&](uint64_t tick, const std::vector<uint8_t>& b, bool to_world, uint32_t loss_pct) {
            if (rnd() % 100 < loss_pct) return;
            const int copies = rnd() % 100 < 10 ? 2 : 1;
            for (int c = 0; c < copies; c++) link.push_back(Msg{tick + rnd() % 41, b, to_world});
        };
        const uint32_t loss = round == 0 ? 0 : round == 1 ? 30 : 60;
        uint64_t tick = 0; uint64_t corrections = 0;
        for (; tick < 4000; tick++) {
            if (tick < 3000 && tick % 7 == 0) { const uint32_t a = 1 + rnd() % 20; const uint16_t i = rnd() % 6; const uint32_t v = rnd() % 8000; game[{a, i}] = v; l.want(a, i, v); }     // some over the bound
            w.down = tick >= 500 && tick < 800;                                                // an outage
            for (const auto& b : due_(l, tick)) send(tick, b, true, loss);
            for (size_t k = 0; k < link.size();) {
                if (link[k].at > tick) { k++; continue; }
                Msg m = std::move(link[k]); link.erase(link.begin() + long(k));
                if (m.to_world) { const auto a = w.answer(m.bytes); if (!a.empty()) send(tick, a, false, loss); }
                else { std::vector<Correction> cor; l.on_datagram(m.bytes.data(), m.bytes.size(), &cor); for (const Correction& c : cor) { game[{c.account, c.item}] = c.keel_total; l.want(c.account, c.item, c.keel_total); corrections++; } }
            }
            if (tick >= 3000 && l.unsettled() == 0 && link.empty()) break;
        }
        CHECK(l.unsettled() == 0, "round %d (loss %u%%): everything settled by tick %llu", round, loss, (unsigned long long)tick);
        bool equal = true; size_t n = 0;
        for (const auto& [k, v] : game) { const auto it = w.keel.find(k); const uint32_t kv = it == w.keel.end() ? 0 : it->second; n++; if (kv != v) { equal = false; std::printf("   differs: account %u item %u game %u keel %u\n", k.first, k.second, v, kv); } }
        CHECK(equal, "round %d: the world holds exactly what the game holds (%zu entries)", round, n);
        bool bounded = true; for (const auto& [k, v] : w.keel) if (v > w.bound) bounded = false;
        CHECK(bounded, "round %d: nothing above the bound was ever stored", round);
        CHECK(corrections > 0 || round == 99, "round %d: some totals were over the bound and were corrected (%llu)", round, (unsigned long long)corrections);
        for (const auto& [k, v] : w.keel) { mixv(k.first); mixv(k.second); mixv(v); }
        mixv(l.stats().batches); mixv(l.stats().resends); mixv(corrections); mixv(tick);
        std::printf("round %d: loss %u%%, %llu batches, %llu resends, %llu stale ACKs, %llu corrections, settled at tick %llu\n", round, loss, (unsigned long long)l.stats().batches, (unsigned long long)l.stats().resends, (unsigned long long)l.stats().stale, (unsigned long long)corrections, (unsigned long long)tick);
    }
}

static void scenario_j() {
    // reordering: an older batch arriving after a newer one must not undo it
    World w;
    Ledger l(kServer, K);
    std::vector<Correction> cor; uint32_t t = 0;
    l.want(1, 0, 5);
    auto d1 = due_(l, 0);
    l.want(1, 0, 7);
    auto d2 = due_(l, 1);
    const auto a2 = w.answer(d2[0]);                       // the newer batch arrives first
    const auto a1 = w.answer(d1[0]);                       // the older one arrives late
    CHECK(kv(w.keel, 1, 0) == 7 && w.superseded == 1, "the world keeps 7: the older batch is superseded (%u)", kv(w.keel, 1, 0));
    l.on_datagram(a2.data(), a2.size(), &cor); l.on_datagram(a1.data(), a1.size(), &cor);
    CHECK(l.settled(1) && l.acked(1, 0, &t) && t == 7, "the game and the world agree on 7");
    // a datagram from before the world process's start is dropped without an answer
    World fresh; fresh.floor = 1000000000ull + 100000;
    Ledger old(kServer, K);
    old.want(2, 0, 9);
    auto d = due_(old, 0);                                  // sequence ~ 1e9: before the floor
    CHECK(fresh.answer(d[0]).empty() && fresh.dropped_old == 1 && fresh.keel.empty(), "a batch older than the world's start is dropped and applied nowhere");
    d = due_(old, 100000 / 16667 + 400);                    // a resend after the start: newer than the floor
    CHECK(d.size() == 1 && !fresh.answer(d[0]).empty() && kv(fresh.keel, 2, 0) == 9, "the resend after the start is applied");
    // sequence numbers: never equal, always rising, at least the clock
    Ledger s(kServer, K);
    uint64_t prev = 0; bool rising = true, clock_ok = true;
    for (uint64_t k = 0; k < 50; k++) {
        s.want(5, 0, uint32_t(k + 1));
        auto b = s.due(k, 5000 + (k % 3 == 0 ? 0 : k * 100));     // the clock stands still for some calls
        uint32_t sv; uint64_t q; std::vector<Entry> es;
        if (b.empty() || !decode_batch(K, b[0].data(), b[0].size(), &sv, &q, &es)) { rising = false; continue; }
        if (q <= prev) rising = false;
        if (q < 5000 + (k % 3 == 0 ? 0 : k * 100)) clock_ok = false;
        prev = q;
    }
    CHECK(rising && clock_ok, "sequence numbers always rise and are never below the clock");
    mixv(prev);
}

static void scenario_k() {
    // N3.3: the MOVE and MOVED datagrams, and the answer 'elsewhere'
    uint32_t server = 0; uint64_t seq = 0;
    std::vector<Entry> es = {{101, 2, 0}, {0xffffffffu, 65535, 7}};
    const std::vector<uint8_t> m = encode_move(K, kServer, 0x0102030405060708ull, es);
    std::vector<Entry> got;
    CHECK(decode_move(K, m.data(), m.size(), &server, &seq, &got) && server == kServer && seq == 0x0102030405060708ull && got.size() == 2 && got[0].account == 101 && got[0].item == 2 && got[1].item == 65535, "a MOVE round-trips");
    CHECK(!decode_batch(K, m.data(), m.size(), &server, &seq, &got) && !decode_read(K, m.data(), m.size(), &server, &seq, &got), "a MOVE is neither a BATCH nor a READ");
    const std::vector<uint8_t> b = encode_batch(K, kServer, 5, es);
    CHECK(!decode_move(K, b.data(), b.size(), &server, &seq, &got), "a BATCH is not a MOVE");
    const std::vector<Answer> as = {{101, 2, Result::Ok, 0}, {102, 2, Result::UnknownItem, 0}, {103, 2, Result::Unavailable, 0}, {104, 2, Result::Elsewhere, 0}};
    const std::vector<uint8_t> a = encode_moved(K, kServer, 77, as);
    std::vector<Answer> back;
    CHECK(decode_moved(K, a.data(), a.size(), &server, &seq, &back) && seq == 77 && back.size() == 4 && back[3].result == Result::Elsewhere, "a MOVED round-trips, with every answer a MOVE can have");
    CHECK(!decode_ack(K, a.data(), a.size(), &server, &seq, &back) && !decode_loaded(K, a.data(), a.size(), &server, &seq, &back), "a MOVED is neither an ACK nor a LOADED");
    const std::vector<Answer> bad = {{101, 2, Result::Bound, 3}};
    const std::vector<uint8_t> bm = encode_moved(K, kServer, 1, bad);
    CHECK(!decode_moved(K, bm.data(), bm.size(), &server, &seq, &back), "'over the bound' is no answer to a MOVE");
    CHECK(kind_of(m.data(), m.size()) == Kind::Move && kind_of(a.data(), a.size()) == Kind::Moved, "the kinds are told apart");
    const std::vector<uint8_t> ld = encode_loaded(K, kServer, 3, {{101, 0, Result::Elsewhere, 0}});
    CHECK(decode_loaded(K, ld.data(), ld.size(), &server, &seq, &back) && back[0].result == Result::Elsewhere, "'elsewhere' answers a READ");
    int accepted = 0;
    for (size_t n = 0; n < m.size(); n++) if (decode_move(K, m.data(), n, &server, &seq, &got)) accepted++;
    for (size_t i = 0; i < m.size(); i++) for (int bit = 0; bit < 8; bit++) { std::vector<uint8_t> c = m; c[i] = uint8_t(c[i] ^ (1u << bit)); if (decode_move(K, c.data(), c.size(), &server, &seq, &got)) accepted++; }
    CHECK(accepted == 0, "no truncation and no flipped bit of a MOVE is accepted (%d)", accepted);
    // the ledger: an account that moved away is answered 'elsewhere': what is held of it goes nowhere, nothing is sent again, and the ledger counts it settled
    Ledger l(kServer, K); std::vector<Correction> cor; uint32_t t = 0;
    l.want(7, 0, 5); l.want(7, 1, 2);
    auto d = due_(l, 0);
    CHECK(d.size() == 1, "one batch");
    uint32_t sv; uint64_t q; std::vector<Entry> sent; decode_batch(K, d[0].data(), d[0].size(), &sv, &q, &sent);
    std::vector<Answer> ans; for (const Entry& e : sent) ans.push_back(Answer{e.account, e.item, Result::Elsewhere, 0});
    const std::vector<uint8_t> ack = encode_ack(K, kServer, q, ans);
    l.on_datagram(ack.data(), ack.size(), &cor);
    CHECK(l.settled(7) && !l.acked(7, 0, &t) && cor.empty() && l.stats().elsewhere == 2, "'elsewhere': settled, no number acknowledged, no correction (%llu)", (unsigned long long)l.stats().elsewhere);
    uint64_t tick = 1; size_t resent = 0; for (; tick < 600; tick++) resent += due_(l, tick).size();
    CHECK(resent == 0, "and never sent again (%zu)", resent);
    l.want(7, 0, 6);
    l.seed(7, 0, 3);
    CHECK(l.acked(7, 0, &t) && t == 3, "seeding after a return gives the cell a number again");
    mixv(m.size()); mixv(a.size()); for (uint8_t c : m) mixv(c); mixv(accepted);
}

int main() {
    scenario_a(); scenario_b(); scenario_c(); scenario_d(); scenario_e(); scenario_f(); scenario_g(); scenario_h(); scenario_i(); scenario_j(); scenario_k();
    std::printf("KEEL_HASH %016llx\n", (unsigned long long)g_hash);
    std::printf("keel_test: %d checks, %d failed\n", g_checks, g_failed);
    return g_failed ? 1 : 0;
}
