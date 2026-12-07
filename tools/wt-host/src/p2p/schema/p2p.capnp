@0xcabcab7b6c5f4a31;

# WT-owned P2P wire schema. IDs and field ordinals are part of the WT protocol.

struct PublicKey {
  algorithm @0 :UInt16;
  data @1 :Data;
}

struct PeerInfo {
  id @0 :Data;
  addrs @1 :List(Data);
}

struct AutoNatV1 {
  union {
    dial @0 :PeerInfo;
    dialResponse @1 :DialResponse;
  }
  struct DialResponse {
    status @0 :UInt16;
    statusText @1 :Text;
    addr @2 :Data;
  }
}

struct NatV1Frame {
  messageType @0 :UInt16;
  status @1 :UInt16;
  peerId @2 :Data;
  addrs @3 :List(Data);
  statusText @4 :Text;
  addr @5 :Data;
}

struct NatV2Frame {
  messageType @0 :UInt16;
  status @1 :UInt16;
  index @2 :UInt32;
  dialStatus @3 :UInt16;
  numBytes @4 :UInt64;
  nonce @5 :UInt64;
  addrs @6 :List(Data);
  data @7 :Data;
}

struct NatDialBack {
  status @0 :UInt16;
  nonce @1 :UInt64;
  addr @2 :Data;
}

struct AutoNatV2Request {
  union {
    dialRequest @0 :DialRequest;
    dialDataRequest @1 :DialDataRequest;
  }
  struct DialRequest {
    addrs @0 :List(Data);
    nonce @1 :UInt64;
  }
  struct DialDataRequest {
    addrs @0 :List(Data);
    data @1 :Data;
    nonce @2 :UInt64;
  }
}

struct AutoNatV2Response {
  union {
    dialResponse @0 :DialResponse;
    dialDataResponse @1 :DialDataResponse;
  }
  struct DialResponse {
    status @0 :UInt16;
    addr @1 :Data;
    nonce @2 :UInt64;
  }
  struct DialDataResponse {
    status @0 :UInt16;
    data @1 :Data;
    nonce @2 :UInt64;
  }
}

struct AutoNatV2DialBack {
  status @0 :UInt16;
  addr @1 :Data;
  nonce @2 :UInt64;
}

struct Dcutr {
  type @0 :UInt16;
  observedAddrs @1 :List(Data);
}

struct RelayLimit {
  durationSec @0 :UInt32;
  dataBytes @1 :UInt64;
}

struct RelayReservation {
  expireUnix @0 :UInt64;
  addrs @1 :List(Data);
  voucher @2 :Data;
}

struct RelayHop {
  type @0 :UInt16;
  peer @1 :PeerInfo;
  reservation @2 :RelayReservation;
  limit @3 :RelayLimit;
  status @4 :UInt16;
}

struct RelayHopFrame {
  messageType @0 :UInt16;
  status @1 :UInt16;
  peerId @2 :Data;
  peerAddrs @3 :List(Data);
  expireUnix @4 :UInt64;
  reservationAddrs @5 :List(Data);
  voucher @6 :Data;
  limitDurationSec @7 :UInt32;
  limitDataBytes @8 :UInt64;
  hasPeer @9 :Bool;
  hasReservation @10 :Bool;
  hasLimit @11 :Bool;
  hasStatus @12 :Bool;
  limitHasDuration @13 :Bool;
  limitHasDataBytes @14 :Bool;
}

struct RelayStop {
  type @0 :UInt16;
  peer @1 :PeerInfo;
  limit @2 :RelayLimit;
  status @3 :UInt16;
}

struct RelayStopFrame {
  messageType @0 :UInt16;
  status @1 :UInt16;
  peerId @2 :Data;
  peerAddrs @3 :List(Data);
  limitDurationSec @4 :UInt32;
  limitDataBytes @5 :UInt64;
  hasPeer @6 :Bool;
  hasLimit @7 :Bool;
  hasStatus @8 :Bool;
  limitHasDuration @9 :Bool;
  limitHasDataBytes @10 :Bool;
}

struct RelayReservationVoucher {
  relayId @0 :Data;
  peerId @1 :Data;
  expiresUnixNanos @2 :UInt64;
}

struct Identify {
  protocolVersion @0 :Text;
  agentVersion @1 :Text;
  publicKey @2 :Data;
  listenAddrs @3 :List(Data);
  protocols @4 :List(Text);
  observedAddr @5 :Data;
  signedPeerRecord @6 :Data;
}

struct PeerRecord {
  peerId @0 :Data;
  seq @1 :UInt64;
  addrs @2 :List(Data);
}

struct SignedEnvelope {
  publicKey @0 :Data;
  payloadType @1 :Data;
  payload @2 :Data;
  signature @3 :Data;
}

struct GossipMessage {
  from @0 :Data;
  data @1 :Data;
  seqno @2 :Data;
  topic @3 :Text;
  signature @4 :Data;
  key @5 :Data;
}

struct GossipSubscription {
  subscribe @0 :Bool;
  topic @1 :Text;
}

struct GossipIHave {
  topic @0 :Text;
  messageIds @1 :List(Data);
}

struct GossipIWant {
  messageIds @0 :List(Data);
}

struct GossipGraft {
  topic @0 :Text;
}

struct GossipPeerInfo {
  peerId @0 :Data;
  signedPeerRecord @1 :Data;
}

struct GossipPrune {
  topic @0 :Text;
  backoffSeconds @1 :UInt64;
  peers @2 :List(Data);
  hasBackoff @3 :Bool;
}

struct GossipControl {
  # Each entry is a canonical flat Cap'n Proto encoding of the named struct.
  ihave @0 :List(Data);
  iwant @1 :List(Data);
  graft @2 :List(Data);
  prune @3 :List(Data);
  idontwant @4 :List(Data);
  partialMessages @5 :Bool;
  partialMessagesSet @6 :Bool;
  extensions @7 :Data;
}

struct GossipRpc {
  # Entries are canonical encodings of GossipSubscription and GossipMessage.
  subscriptions @0 :List(Data);
  publishes @1 :List(Data);
  control @2 :Data;
}
