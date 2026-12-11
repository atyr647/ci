// E10 part 3 (N3): what a game server tells Keel about what its players own, as pure data (decisions/e10-keel-bridge-2026-12-11.md). No sockets, no clock, no scene: the owner hands in datagrams and
// the tick number, and sends what due() returns.
//
// The protocol CKB1 (the same bytes proof/keel-bridge/celori_world.py speaks): a BATCH of ABSOLUTE totals ("account A holds T of item I"), answered by an ACK that has Keel's own number for every entry.
// Because a total is absolute, a datagram that is lost, duplicated, reordered or repeated after a restart of either side cannot double-commit anything: applying it again is applying the same state.
// The ledger keeps, per (account, item), the total the game wants, the number Keel last acknowledged, and what is in flight.
//
// Keel is the authority for what a number may be: a total above the ruleset's bound is refused and Keel's own number comes back as a Correction (the game lowers its inventory to it).
#pragma once
#include <cstdint>
#include <map>
#include <set>
#include <utility>
#include <vector>

#include "protocol.hpp"

namespace celori::net::keel {

// the datagram limit is the game protocol's (net/protocol.hpp kMaxDatagram = 1200, also the host's limit)
constexpr size_t kTag = 16;
constexpr size_t kHeader = 4 + 1 + 4 + 8 + 2;
constexpr size_t kBatchEntry = 10, kAckEntry = 11;
constexpr size_t kMaxBatchEntries = (kMaxDatagram - kHeader - kTag) / kAckEntry;      // so that every BATCH can be answered in one ACK (105)
enum class Result : uint8_t { Ok = 0, Bound = 1, UnknownItem = 2, Unavailable = 3, Superseded = 4, Elsewhere = 5 };      // Superseded: not applied, a batch with a newer sequence already covered this entry; the total is Keel's number; Elsewhere (N3.3): the account lives in another region (or is being moved): nothing was read or written

struct Entry { uint32_t account = 0; uint16_t item = 0; uint32_t total = 0; };
struct Answer { uint32_t account = 0; uint16_t item = 0; Result result = Result::Ok; uint32_t total = 0; };

std::vector<uint8_t> encode_batch(const Key& key, uint32_t server, uint64_t seq, const std::vector<Entry>& entries);       // at most kMaxBatchEntries
std::vector<uint8_t> encode_ack(const Key& key, uint32_t server, uint64_t seq, const std::vector<Answer>& answers);
// Each returns false for anything that is not a good datagram of its kind (a bad tag, size, version, an entry count of 0 or above the limit): nothing is decoded.
bool decode_batch(const Key& key, const uint8_t* data, size_t size, uint32_t* server, uint64_t* seq, std::vector<Entry>* out);
bool decode_ack(const Key& key, const uint8_t* data, size_t size, uint32_t* server, uint64_t* seq, std::vector<Answer>* out);

// N3.2: reading Keel's numbers without writing (a player's inventory on join). READ has the layout of BATCH (totals ignored), LOADED the layout of ACK; the sequence is echoed so the asker can match the
// answer to its request. Only Ok, UnknownItem and Unavailable are answers to a READ.
std::vector<uint8_t> encode_read(const Key& key, uint32_t server, uint64_t seq, const std::vector<Entry>& entries);
std::vector<uint8_t> encode_loaded(const Key& key, uint32_t server, uint64_t seq, const std::vector<Answer>& answers);
bool decode_read(const Key& key, const uint8_t* data, size_t size, uint32_t* server, uint64_t* seq, std::vector<Entry>* out);
bool decode_loaded(const Key& key, const uint8_t* data, size_t size, uint32_t* server, uint64_t* seq, std::vector<Answer>* out);
// N3.3: handing an account to another region. MOVE has the layout of BATCH with the destination region in the item field (the total is ignored); MOVED has the layout of ACK (item = the destination).
// Ok: the account now lives in that region (or already did); UnknownItem: no such region; Unavailable: not now, ask again; Elsewhere: it lives in a third region.
std::vector<uint8_t> encode_move(const Key& key, uint32_t server, uint64_t seq, const std::vector<Entry>& entries);
std::vector<uint8_t> encode_moved(const Key& key, uint32_t server, uint64_t seq, const std::vector<Answer>& answers);
bool decode_move(const Key& key, const uint8_t* data, size_t size, uint32_t* server, uint64_t* seq, std::vector<Entry>* out);
bool decode_moved(const Key& key, const uint8_t* data, size_t size, uint32_t* server, uint64_t* seq, std::vector<Answer>* out);
enum class Kind : uint8_t { None = 0, Batch = 1, Ack = 2, Read = 3, Loaded = 4, Move = 5, Moved = 6 };
Kind kind_of(const uint8_t* data, size_t size);      // the type byte of a datagram that looks like CKB1 (the tag is not checked here: each decode_* does that)

struct Correction { uint32_t account = 0; uint16_t item = 0; uint32_t keel_total = 0; };      // Keel holds less than the game wanted (the ruleset's bound): the game lowers its number to this

struct LedgerConfig {
    uint32_t resend_ticks = 60;           // an unanswered batch is sent again after this many ticks (policy, not measured)
    uint32_t max_batches_per_tick = 2;    // bound on the burst a tick may send (policy)
};
struct LedgerStats { uint64_t batches = 0, entries = 0, resends = 0, acks = 0, bad = 0, stale = 0, bound = 0, unknown_item = 0, unavailable = 0, corrections = 0, elsewhere = 0; };

class Ledger {
public:
    Ledger(uint32_t server, Key key, LedgerConfig cfg = {}) : server_(server), key_(key), cfg_(cfg) {}
    // The game's number for one (account, item); the latest call wins. Idempotent: the same number again changes nothing.
    void want(uint32_t account, uint16_t item, uint32_t total);
    // The datagrams to send at `tick` (batches of what is unacknowledged, or unanswered for resend_ticks). `now_us`: wall-clock microseconds; a batch's sequence number is at least that and always higher than the last one,
    // so the world process can refuse every datagram older than its own start and every older batch for an entry (a delayed datagram can never undo a newer number).
    std::vector<std::vector<uint8_t>> due(uint64_t tick, uint64_t now_us);
    // A datagram from the world process: false (counted in stats.bad) when it is not a good ACK for this server. Corrections to apply go to *out.
    bool on_datagram(const uint8_t* data, size_t size, std::vector<Correction>* out);
    // Every entry of `account` is acknowledged at its wanted number (or permanently refused): nothing of it is lost if the server goes now.
    bool settled(uint32_t account) const;
    // Forgets the accounts not in `present` whose entries are all settled (memory stays bounded by the players present).
    void prune(const std::set<uint32_t>& present);
    size_t unsettled() const;
    const LedgerStats& stats() const { return stats_; }
    // Keel's number, if it has answered for this entry.
    bool acked(uint32_t account, uint16_t item, uint32_t* total) const;
    // The number Keel holds, read on join (N3.2): the cell is acknowledged at `total` and wanted at `total`, nothing to send. Only for an account that is settled (no number of it in flight).
    void seed(uint32_t account, uint16_t item, uint32_t total);
    size_t cells() const { return cells_.size(); }

private:
    struct Cell { uint32_t wanted = 0; bool has_acked = false; uint32_t acked = 0; bool inflight = false; uint32_t sent_total = 0; uint64_t sent_tick = 0, sent_seq = 0, same_since = 0, applied_seq = 0, retry_at = 0; bool permanent = false; };
    static bool needs(const Cell& c) { return !c.permanent && (!c.has_acked || c.acked != c.wanted); }
    uint32_t server_; Key key_; LedgerConfig cfg_;
    std::map<std::pair<uint32_t, uint16_t>, Cell> cells_;
    uint64_t seq_ = 0, now_ = 0;
    LedgerStats stats_;
};

}  // namespace celori::net::keel
