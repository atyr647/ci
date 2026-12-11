// Gate controls only: -DCELORI_KEEL_MUTATION=N breaks one rule (tools/e10_keel_controls.py). 0 in every real build.
#ifndef CELORI_KEEL_MUTATION
#define CELORI_KEEL_MUTATION 0
#endif
#include "keel_ledger.hpp"

#include <algorithm>
#include <cstring>

#include "monocypher.h"

namespace celori::net::keel {
namespace {
constexpr uint8_t kBatch = 1, kAck = 2, kRead = 3, kLoaded = 4, kMove = 5, kMoved = 6;
constexpr uint8_t kMagic[4] = {'C', 'K', 'B', '1'};

struct Put {
    std::vector<uint8_t>& b;
    void u8(uint8_t v) { b.push_back(v); }
    void u16(uint16_t v) { for (int i = 0; i < 2; i++) b.push_back(uint8_t(v >> (8 * i))); }
    void u32(uint32_t v) { for (int i = 0; i < 4; i++) b.push_back(uint8_t(v >> (8 * i))); }
    void u64(uint64_t v) { for (int i = 0; i < 8; i++) b.push_back(uint8_t(v >> (8 * i))); }
};
struct Get {
    const uint8_t* p; size_t n, at = 0; bool bad = false;
    bool need(size_t k) { if (bad || n - at < k) { bad = true; return false; } return true; }
    uint8_t u8() { if (!need(1)) return 0; return p[at++]; }
    uint16_t u16() { if (!need(2)) return 0; uint16_t v = uint16_t(p[at] | (p[at + 1] << 8)); at += 2; return v; }
    uint32_t u32() { if (!need(4)) return 0; uint32_t v = 0; for (int i = 0; i < 4; i++) v |= uint32_t(p[at + i]) << (8 * i); at += 4; return v; }
    uint64_t u64() { if (!need(8)) return 0; uint64_t v = 0; for (int i = 0; i < 8; i++) v |= uint64_t(p[at + i]) << (8 * i); at += 8; return v; }
};

void seal(const Key& key, std::vector<uint8_t>& b) {
    uint8_t tag[kTag];
    crypto_blake2b_keyed(tag, kTag, key.data(), key.size(), b.data(), b.size());
    b.insert(b.end(), tag, tag + kTag);
}

// The body of a datagram whose tag is good (constant-time compare), or nullptr.
bool open_body(const Key& key, const uint8_t* data, size_t size, size_t* body) {
    if (size < kHeader + kTag || size > kMaxDatagram) return false;
    *body = size - kTag;
    if (CELORI_KEEL_MUTATION == 1) return true;                  // control 1: the tag is never checked
    uint8_t tag[kTag];
    crypto_blake2b_keyed(tag, kTag, key.data(), key.size(), data, *body);
    return crypto_verify16(tag, data + *body) == 0;
}

bool header(Get& g, uint8_t want, uint32_t* server, uint64_t* seq, uint16_t* n) {
    uint8_t magic[4]; for (uint8_t& m : magic) m = g.u8();
    const uint8_t type = g.u8();
    *server = g.u32(); *seq = g.u64(); *n = g.u16();
    return !g.bad && std::memcmp(magic, kMagic, 4) == 0 && type == want;
}
}  // namespace

static std::vector<uint8_t> encode_entries(uint8_t kind, const Key& key, uint32_t server, uint64_t seq, const std::vector<Entry>& entries) {
    std::vector<uint8_t> b; Put p{b};
    for (uint8_t m : kMagic) p.u8(m);
    p.u8(kind); p.u32(server); p.u64(seq); p.u16(uint16_t(entries.size()));
    for (const Entry& e : entries) { p.u32(e.account); p.u16(e.item); p.u32(e.total); }
    seal(key, b);
    return b;
}

static std::vector<uint8_t> encode_answers(uint8_t kind, const Key& key, uint32_t server, uint64_t seq, const std::vector<Answer>& answers) {
    std::vector<uint8_t> b; Put p{b};
    for (uint8_t m : kMagic) p.u8(m);
    p.u8(kind); p.u32(server); p.u64(seq); p.u16(uint16_t(answers.size()));
    for (const Answer& a : answers) { p.u32(a.account); p.u16(a.item); p.u8(uint8_t(a.result)); p.u32(a.total); }
    seal(key, b);
    return b;
}

static bool decode_entries(uint8_t kind, const Key& key, const uint8_t* data, size_t size, uint32_t* server, uint64_t* seq, std::vector<Entry>* out) {
    size_t body;
    if (!open_body(key, data, size, &body)) return false;
    Get g{data, body};
    uint16_t n;
    if (!header(g, kind, server, seq, &n) || n == 0 || n > kMaxBatchEntries || body != kHeader + kBatchEntry * n) return false;
    out->clear();
    for (uint16_t i = 0; i < n; i++) { Entry e; e.account = g.u32(); e.item = g.u16(); e.total = g.u32(); out->push_back(e); }
    return !g.bad;
}

static bool decode_answers(uint8_t kind, const Key& key, const uint8_t* data, size_t size, uint32_t* server, uint64_t* seq, std::vector<Answer>* out) {
    size_t body;
    if (!open_body(key, data, size, &body)) return false;
    Get g{data, body};
    uint16_t n;
    if (!header(g, kind, server, seq, &n) || n > kMaxBatchEntries || body != kHeader + kAckEntry * n) return false;
    out->clear();
    for (uint16_t i = 0; i < n; i++) {
        Answer a; a.account = g.u32(); a.item = g.u16(); const uint8_t r = g.u8(); a.total = g.u32();
        if (r > uint8_t(Result::Elsewhere)) return false;
        a.result = Result(r); out->push_back(a);
    }
    return !g.bad;
}

std::vector<uint8_t> encode_batch(const Key& key, uint32_t server, uint64_t seq, const std::vector<Entry>& entries) { return encode_entries(kBatch, key, server, seq, entries); }
std::vector<uint8_t> encode_read(const Key& key, uint32_t server, uint64_t seq, const std::vector<Entry>& entries) { return encode_entries(kRead, key, server, seq, entries); }
std::vector<uint8_t> encode_ack(const Key& key, uint32_t server, uint64_t seq, const std::vector<Answer>& answers) { return encode_answers(kAck, key, server, seq, answers); }
std::vector<uint8_t> encode_loaded(const Key& key, uint32_t server, uint64_t seq, const std::vector<Answer>& answers) { return encode_answers(kLoaded, key, server, seq, answers); }
bool decode_batch(const Key& key, const uint8_t* data, size_t size, uint32_t* server, uint64_t* seq, std::vector<Entry>* out) { return decode_entries(kBatch, key, data, size, server, seq, out); }
bool decode_read(const Key& key, const uint8_t* data, size_t size, uint32_t* server, uint64_t* seq, std::vector<Entry>* out) { return decode_entries(kRead, key, data, size, server, seq, out); }
bool decode_ack(const Key& key, const uint8_t* data, size_t size, uint32_t* server, uint64_t* seq, std::vector<Answer>* out) { return decode_answers(kAck, key, data, size, server, seq, out); }
bool decode_loaded(const Key& key, const uint8_t* data, size_t size, uint32_t* server, uint64_t* seq, std::vector<Answer>* out) {
    if (!decode_answers(kLoaded, key, data, size, server, seq, out)) return false;
    for (const Answer& a : *out) if (a.result != Result::Ok && a.result != Result::UnknownItem && a.result != Result::Unavailable && a.result != Result::Elsewhere) return false;      // nothing else answers a READ
    return true;
}
std::vector<uint8_t> encode_move(const Key& key, uint32_t server, uint64_t seq, const std::vector<Entry>& entries) { return encode_entries(kMove, key, server, seq, entries); }
std::vector<uint8_t> encode_moved(const Key& key, uint32_t server, uint64_t seq, const std::vector<Answer>& answers) { return encode_answers(kMoved, key, server, seq, answers); }
bool decode_move(const Key& key, const uint8_t* data, size_t size, uint32_t* server, uint64_t* seq, std::vector<Entry>* out) { return decode_entries(kMove, key, data, size, server, seq, out); }
bool decode_moved(const Key& key, const uint8_t* data, size_t size, uint32_t* server, uint64_t* seq, std::vector<Answer>* out) {
    if (!decode_answers(kMoved, key, data, size, server, seq, out)) return false;
    for (const Answer& a : *out) if (a.result != Result::Ok && a.result != Result::UnknownItem && a.result != Result::Unavailable && a.result != Result::Elsewhere) return false;      // nothing else answers a MOVE
    return true;
}
Kind kind_of(const uint8_t* data, size_t size) {
    if (size < kHeader + kTag || std::memcmp(data, kMagic, 4) != 0 || data[4] < kBatch || data[4] > kMoved) return Kind::None;
    return Kind(data[4]);
}

void Ledger::seed(uint32_t account, uint16_t item, uint32_t total) {
    Cell& c = cells_[{account, item}];
    c.wanted = total; c.has_acked = true; c.acked = total; c.inflight = false; c.permanent = false; c.retry_at = 0;
}

void Ledger::want(uint32_t account, uint16_t item, uint32_t total) {
    Cell& c = cells_[{account, item}];
    if (CELORI_KEEL_MUTATION == 2 && c.wanted != 0) return;         // control 2: the first number wanted stays (a later change is never sent)
    c.wanted = total;
}

std::vector<std::vector<uint8_t>> Ledger::due(uint64_t tick, uint64_t now_us) {
    now_ = tick;
    std::vector<std::vector<uint8_t>> out;
    std::vector<Entry> batch;
    std::vector<std::pair<uint32_t, uint16_t>> keys;
    auto flush = [&]() {
        if (batch.empty()) return;
        seq_ = std::max(seq_ + 1, CELORI_KEEL_MUTATION == 14 ? uint64_t(0) : now_us);      // control 14: the sequence is a plain counter (a restarted game server's batches would look older than the world process's start)
        const uint64_t seq = seq_;
        for (const auto& k : keys) {
            Cell& c = cells_[k];
            if (!(c.inflight && c.sent_total == c.wanted)) c.same_since = seq;           // a repeat of the same number keeps the first of the run: an answer to any of them says the same thing
            c.sent_seq = seq; c.sent_tick = tick; c.sent_total = c.wanted; c.inflight = true;
        }
        out.push_back(encode_batch(key_, server_, seq, batch));
        stats_.batches++; stats_.entries += batch.size();
        batch.clear(); keys.clear();
    };
    const size_t limit = CELORI_KEEL_MUTATION == 3 ? kMaxBatchEntries + 1 : kMaxBatchEntries;       // control 3: a batch one entry over what an ACK can answer
    for (auto& [k, c] : cells_) {
        if (!(needs(c) || (c.inflight && CELORI_KEEL_MUTATION != 15)) || tick < c.retry_at) continue;      // an entry in flight is owed an answer even when Keel's last number already equals the want (a different number may still arrive); control 15: only entries that need a number are repeated
        if (c.inflight && c.sent_total == c.wanted && tick - c.sent_tick < cfg_.resend_ticks && CELORI_KEEL_MUTATION != 4) continue;      // control 4: sent again every tick (no wait for the answer)
        if (c.inflight && c.sent_total == c.wanted && CELORI_KEEL_MUTATION != 5) stats_.resends++;                                          // control 5 counts nothing (the stat is checked)
        if (batch.size() == limit) { flush(); if (out.size() >= cfg_.max_batches_per_tick) break; }
        batch.push_back(Entry{k.first, k.second, c.wanted});
        keys.push_back(k);
    }
    if (out.size() < cfg_.max_batches_per_tick) flush();
    return out;
}

bool Ledger::on_datagram(const uint8_t* data, size_t size, std::vector<Correction>* out) {
    uint32_t server; uint64_t seq; std::vector<Answer> answers;
    if (!decode_ack(key_, data, size, &server, &seq, &answers) || (server != server_ && CELORI_KEEL_MUTATION != 6)) { stats_.bad++; return false; }      // control 6: an answer for another server is taken
    stats_.acks++;
    for (const Answer& a : answers) {
        const auto it = cells_.find({a.account, a.item});
        if (it == cells_.end()) continue;
        Cell& c = it->second;
        if (seq < c.applied_seq && CELORI_KEEL_MUTATION != 7) { stats_.stale++; continue; }         // control 7: an older answer overwrites a newer one
        c.applied_seq = std::max(c.applied_seq, seq);
        if (seq >= c.same_since || CELORI_KEEL_MUTATION == 8) c.inflight = false;                    // an answer to any batch of the newest number's run ends the wait (a slow link: the answers come after the resends); control 8: any answer ends the wait, even one for an older number
        switch (a.result) {
        case Result::Ok: case Result::Superseded: c.has_acked = true; c.acked = a.total; break;
        case Result::Bound:
            c.has_acked = true; c.acked = a.total; stats_.bound++;
            if (CELORI_KEEL_MUTATION != 9) { out->push_back(Correction{a.account, a.item, a.total}); stats_.corrections++; }      // control 9: the game is never told Keel's number
            break;
        case Result::UnknownItem: stats_.unknown_item++; if (CELORI_KEEL_MUTATION != 10) c.permanent = true; break;      // control 10: an item Keel does not know is asked for forever
        case Result::Elsewhere:      // N3.3: the account lives in another region now (or is being moved): what this server holds of it goes nowhere, so there is nothing left to send
            stats_.elsewhere++; if (CELORI_KEEL_MUTATION != 40) c.permanent = true; else c.retry_at = now_ + cfg_.resend_ticks;      // control 40: asked again forever
            break;
        case Result::Unavailable:
            stats_.unavailable++;
            if (CELORI_KEEL_MUTATION == 11) { c.has_acked = true; c.acked = c.wanted; }                  // control 11: "Keel is unavailable" counts as committed
            else c.retry_at = now_ + cfg_.resend_ticks;
            break;
        }
    }
    return true;
}

bool Ledger::settled(uint32_t account) const {
    for (auto it = cells_.lower_bound({account, 0}); it != cells_.end() && it->first.first == account; ++it) {
        const Cell& c = it->second;
        if (CELORI_KEEL_MUTATION == 12) { if (c.inflight) continue; }                                    // control 12: settled while an answer is still awaited
        if (needs(c) || c.inflight) return false;
    }
    return true;
}

void Ledger::prune(const std::set<uint32_t>& present) {
    for (auto it = cells_.begin(); it != cells_.end();) {
        const bool keep = present.count(it->first.first) != 0 || (!settled(it->first.first) && CELORI_KEEL_MUTATION != 13);      // control 13: an account that left is forgotten even if Keel has not answered
        if (keep) ++it; else it = cells_.erase(it);
    }
}

size_t Ledger::unsettled() const {
    size_t n = 0;
    for (const auto& [k, c] : cells_) if (needs(c) || c.inflight) n++;
    return n;
}

bool Ledger::acked(uint32_t account, uint16_t item, uint32_t* total) const {
    const auto it = cells_.find({account, item});
    if (it == cells_.end() || !it->second.has_acked) return false;
    *total = it->second.acked;
    return true;
}

}  // namespace celori::net::keel
