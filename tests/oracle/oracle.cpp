// oracle - answers of the C++ node to the questions of tests\soldotest.dpr, to compare the two nodes on what the chain itself cannot show:
// the rules after the fork, damaged blocks, things that never happened. How to build it: tests\oracle\build.ps1.
//
//   oracle <cases file> <answers file>
//   oracle make <file>          signed rings and signatures for the tests, new ones each time: tests\data\signed.bin
//   oracle chain <script> <answers>   the same blocks to the core of the C++ node: branches, damaged blocks, roll backs
//   oracle ringct <1|2|3>      a root transaction with fewer outputs than inputs, see "RINGCT" below
//
// cases:   { u8 kind, u32 size, bytes }...     answers: { u32 size, bytes }...
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <iostream>
#include <iterator>
#include <set>
#include <string>
#include <vector>

#include "Common/Math.h"
#include "Common/StringTools.h"
#include "CryptoNoteCore/CryptoNoteFormatUtils.h"
#include "CryptoNoteCore/CryptoNoteTools.h"
#include "CryptoNoteCore/Currency.h"
#include "CryptoNoteCore/Difficulty.h"
#include "CryptoNoteCore/TransactionExtra.h"
#include "CryptoNoteProtocol/CryptoNoteProtocolDefinitions.h"
#include "Logging/LoggerGroup.h"
#include "P2p/LevinProtocol.h"
#include "P2p/P2pProtocolDefinitions.h"
#include "check_coins.h"
#include "crypto/crypto.h"
#include "crypto/hash.h"

extern "C" {
#include "crypto/crypto-ops.h"
#include "crypto/hash-ops.h"
}

using namespace CryptoNote;

namespace {

struct In {
  const uint8_t* at;
  const uint8_t* end;

  template <typename T>
  T get() {
    T value;
    if (static_cast<size_t>(end - at) < sizeof value) throw std::runtime_error("a case is too short");
    std::memcpy(&value, at, sizeof value);
    at += sizeof value;
    return value;
  }
  template <typename T>
  std::vector<T> many(size_t count) {
    std::vector<T> values;
    for (size_t i = 0; i < count; ++i) values.push_back(get<T>());
    return values;
  }
  BinaryArray rest() {
    BinaryArray bytes(at, end);
    at = end;
    return bytes;
  }
};

struct Out {
  std::string bytes;

  template <typename T>
  void put(const T& value) {
    bytes.append(reinterpret_cast<const char*>(&value), sizeof value);
  }
  void blob(const void* data, size_t size) {
    put(static_cast<uint32_t>(size));
    bytes.append(static_cast<const char*>(data), size);
  }
};

bool imagesDiffer(const Transaction& tx) {
  std::set<std::string> seen;
  for (const auto& input : tx.inputs) {
    if (input.type() == typeid(KeyInput) && !seen.insert(Common::podToHex(std::get<KeyInput>(input).keyImage)).second) return false;
  }
  return true;
}

// core::check_tx_semantic()
bool semantic(const Transaction& tx, const Currency& currency) {
  std::string error;
  return !tx.inputs.empty() && check_inputs_types_supported(tx) && !hasDepositTerm(tx) && check_outs_valid(tx, &error) && check_money_overflow(tx) &&
    currency.getTransactionAllInputsAmount(tx) >= get_outs_money_amount(tx) && imagesDiffer(tx) && checkMultisignatureInputsDiff(tx);
}

void answerBlock(const BinaryArray& blob, const Currency& currency, Out& out) {
  Block block = Block{};
  Crypto::Hash hash;
  if (!fromBinaryArray(block, blob) || !get_block_hash(block, hash)) {
    out.put<uint8_t>(0);
    return;
  }
  out.put<uint8_t>(1);
  out.put(hash);
  BinaryArray work;
  getProofOfWorkBlob(block, work);
  out.put(getBinaryArrayHash(work));
  out.put<uint8_t>(currency.checkProofOfWork(block, 1, NULL_HASH));
  out.put<uint64_t>(block.majorVersion < BLOCK_MAJOR_VERSION_3 ? 0 : getObjectBinarySize(makeRootBlockSerializer(block, false, false)));
  out.put<uint32_t>(get_block_height(block));
  out.put(toBinaryArray(block) == blob ? uint8_t(1) : uint8_t(0));
}

void answerTransaction(const BinaryArray& blob, const Currency& currency, Out& out) {
  Transaction tx;
  if (!fromBinaryArray(tx, blob)) {
    out.put<uint8_t>(0);
    return;
  }
  out.put<uint8_t>(1);
  out.put(getObjectHash(tx));
  out.put(getObjectHash(static_cast<const TransactionPrefix&>(tx)));
  out.put(toBinaryArray(tx) == blob ? uint8_t(1) : uint8_t(0));
  out.put<uint8_t>(semantic(tx, currency));
  out.put<uint8_t>(hasDuplicateRingMembers(tx));
  BinaryArray rings;
  for (const auto& input : tx.inputs) {
    if (input.type() == typeid(KeyInput)) {
      for (const uint32_t number : relative_output_offsets_to_absolute(std::get<KeyInput>(input).outputIndexes)) {
        const auto* bytes = reinterpret_cast<const uint8_t*>(&number);
        rings.insert(rings.end(), bytes, bytes + sizeof number);
      }
    }
  }
  out.put(getBinaryArrayHash(rings));
}

void answerExtra(const BinaryArray& blob, Out& out) {
  std::vector<TransactionExtraField> fields;
  out.put<uint8_t>(parseTransactionExtra(blob, fields));
  for (const auto& field : fields) {
    if (field.type() == typeid(TransactionExtraPadding)) {
      out.put<uint8_t>(0);
      out.put<uint64_t>(std::get<TransactionExtraPadding>(field).size);
    } else if (field.type() == typeid(TransactionExtraPublicKey)) {
      out.put<uint8_t>(1);
      out.put(std::get<TransactionExtraPublicKey>(field).publicKey);
    } else if (field.type() == typeid(TransactionExtraNonce)) {
      const auto& nonce = std::get<TransactionExtraNonce>(field).nonce;
      out.put<uint8_t>(2);
      out.blob(nonce.data(), nonce.size());
    } else if (field.type() == typeid(TransactionExtraMergeMiningTag)) {
      const auto& mark = std::get<TransactionExtraMergeMiningTag>(field);
      out.put<uint8_t>(3);
      out.put<uint64_t>(mark.depth);
      out.put(mark.merkleRoot);
    } else if (field.type() == typeid(tx_extra_message)) {
      const auto& data = std::get<tx_extra_message>(field).data;
      out.put<uint8_t>(4);
      out.blob(data.data(), data.size());
    } else {
      out.put<uint8_t>(5);
      out.put<uint64_t>(std::get<TransactionExtraTTL>(field).ttl);
    }
  }
}

const Crypto::KeyImage GROUP_ORDER = {{0xed, 0xd3, 0xf5, 0x5c, 0x1a, 0x63, 0x12, 0x58, 0xd6, 0x9c, 0xf7, 0xa2, 0xde, 0xf9, 0xde, 0x14,
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x10}};
const Crypto::KeyImage NEUTRAL = {{1}};

template <typename To, typename From>
To as(const From& from) {
  static_assert(sizeof(To) == sizeof(From));
  To to;
  std::memcpy(&to, &from, sizeof to);
  return to;
}

// A message of a neighbour: read it and write it again
template <typename Message>
void answerMessage(const BinaryArray& data, Out& out) {
  Message message{};
  if (!LevinProtocol::decode(data, message)) return out.put<uint8_t>(0);
  out.put<uint8_t>(1);
  const BinaryArray again = LevinProtocol::encode(message);
  out.bytes.append(reinterpret_cast<const char*>(again.data()), again.size());
}

void answerMessage(uint32_t command, bool isAnswer, const BinaryArray& data, Out& out) {
  switch (command) {
    case COMMAND_HANDSHAKE::ID:
      return isAnswer ? answerMessage<COMMAND_HANDSHAKE::response>(data, out) : answerMessage<COMMAND_HANDSHAKE::request>(data, out);
    case COMMAND_TIMED_SYNC::ID:
      return isAnswer ? answerMessage<COMMAND_TIMED_SYNC::response>(data, out) : answerMessage<COMMAND_TIMED_SYNC::request>(data, out);
    case COMMAND_PING::ID: return answerMessage<COMMAND_PING::response>(data, out);
    case NOTIFY_NEW_BLOCK::ID: return answerMessage<NOTIFY_NEW_BLOCK::request>(data, out);
    case NOTIFY_NEW_TRANSACTIONS::ID: return answerMessage<NOTIFY_NEW_TRANSACTIONS::request>(data, out);
    case NOTIFY_REQUEST_GET_OBJECTS::ID: return answerMessage<NOTIFY_REQUEST_GET_OBJECTS::request>(data, out);
    case NOTIFY_RESPONSE_GET_OBJECTS::ID: return answerMessage<NOTIFY_RESPONSE_GET_OBJECTS::request>(data, out);
    case NOTIFY_REQUEST_CHAIN::ID: return answerMessage<NOTIFY_REQUEST_CHAIN::request>(data, out);
    case NOTIFY_RESPONSE_CHAIN_ENTRY::ID: return answerMessage<NOTIFY_RESPONSE_CHAIN_ENTRY::request>(data, out);
    case NOTIFY_REQUEST_TX_POOL::ID: return answerMessage<NOTIFY_REQUEST_TX_POOL::request>(data, out);
  }
}

void answer(uint8_t kind, In in, const Currency& currency, const AccountPublicAddress& somebody, Crypto::cn_context& work, Out& out) {
  switch (kind) {
    case 1:
      return answerBlock(in.rest(), currency, out);
    case 2:
      return answerTransaction(in.rest(), currency, out);
    case 3:
      return answerExtra(in.rest(), out);
    case 4: {
      const auto median = in.get<uint64_t>();
      const auto size = in.get<uint64_t>();
      const auto generated = in.get<uint64_t>();
      const auto fee = in.get<uint64_t>();
      const auto height = in.get<uint32_t>();
      const auto previous = in.get<Crypto::Hash>();
      uint64_t reward = 0;
      int64_t emission = 0;
      const bool ok = currency.getBlockReward(median, size, generated, fee, height, reward, emission, previous);
      out.put<uint8_t>(ok);
      out.put<uint64_t>(ok ? reward : 0);
      out.put<uint64_t>(ok ? emission : 0);
      return;
    }
    case 5: {
      const auto height = in.get<uint32_t>();
      const auto count = in.get<uint32_t>();
      const auto times = in.many<uint64_t>(count);
      const auto work = in.many<uint64_t>(count);
      out.put<uint64_t>(currency.nextDifficulty(times, work, height));
      return;
    }
    case 6:
      out.put<uint64_t>(currency.maxBlockCumulativeSize(in.get<uint64_t>()));
      return;
    case 7: {
      const auto count = in.get<uint32_t>();
      const auto leaves = in.many<Crypto::Hash>(count);
      Crypto::Hash root;
      Crypto::tree_hash(leaves.data(), leaves.size(), root);
      out.put(root);
      out.put<uint32_t>(static_cast<uint32_t>(Crypto::tree_depth(count)));
      return;
    }
    case 8: {
      const auto depth = in.get<uint32_t>();
      const auto branch = in.many<Crypto::Hash>(depth);
      const auto leaf = in.get<Crypto::Hash>();
      const auto hasPath = in.get<uint8_t>();
      const auto path = in.get<Crypto::Hash>();
      Crypto::Hash root;
      Crypto::tree_hash_from_branch(branch.data(), branch.size(), leaf, hasPath ? &path : nullptr, root);
      out.put(root);
      return;
    }
    case 9: {
      const auto hash = in.get<Crypto::Hash>();
      out.put<uint8_t>(check_hash(hash, in.get<uint64_t>()));
      return;
    }
    case 10: {
      const auto taken = in.get<uint64_t>();
      const auto due = in.get<uint64_t>();
      const auto fee = in.get<uint64_t>();
      out.put<uint8_t>(currency.isMinerRewardValid(taken, due, fee, in.get<uint32_t>()));
      return;
    }
    case 11: {
      const auto height = in.get<uint32_t>();
      Transaction tx;
      currency.constructMinerTx(height, 0, 100, 0, 0, somebody, tx);
      out.put<uint64_t>(tx.unlockTime);
      out.put<uint32_t>(currency.minedMoneyUnlockWindowAt(height));
      out.put<uint32_t>(static_cast<uint32_t>(currency.difficultyTargetAt(height)));
      return;
    }
    case 12: {
      auto values = in.many<uint64_t>(in.get<uint32_t>());
      out.put<uint64_t>(Common::medianValue(values));
      return;
    }
    case 13: {
      const auto key = in.get<Crypto::PublicKey>();
      const bool isPoint = Crypto::check_key(key);
      out.put<uint8_t>(isPoint);
      out.put<uint8_t>(isPoint && Crypto::scalarmultKey(as<Crypto::KeyImage>(key), GROUP_ORDER) == NEUTRAL);
      return;
    }
    case 14: {
      const auto data = in.rest();
      Crypto::PublicKey point;
      Crypto::hash_data_to_ec(data.data(), data.size(), point);
      out.put(point);
      return;
    }
    case 15: {
      auto a = in.get<Crypto::Hash>();
      const auto key = in.get<Crypto::PublicKey>();
      auto b = in.get<Crypto::Hash>();
      ge_p3 point;
      if (ge_frombytes_vartime(&point, key.data) != 0) return out.put<uint8_t>(0);
      sc_reduce32(a.data);
      sc_reduce32(b.data);
      ge_p2 sum;
      ge_double_scalarmult_base_vartime(&sum, a.data, &point, b.data);
      Crypto::PublicKey result;
      ge_tobytes(result.data, &sum);
      out.put<uint8_t>(1);
      out.put(result);
      return;
    }
    case 16: {
      const auto count = in.get<uint32_t>();
      const auto message = in.get<Crypto::Hash>();
      const auto image = in.get<Crypto::KeyImage>();
      const auto keys = in.many<Crypto::PublicKey>(count);
      const auto signatures = in.many<Crypto::Signature>(count);
      std::vector<const Crypto::PublicKey*> ring;
      bool isRight = count != 0;
      for (const auto& key : keys) {
        isRight = isRight && Crypto::check_key(key);  // the node stops altogether on such a key, the outputs are checked before
        ring.push_back(&key);
      }
      out.put<uint8_t>(isRight && Crypto::check_ring_signature(message, image, ring, signatures.data()));
      return;
    }
    case 17: {
      const auto data = in.rest();
      Crypto::Hash hash;
      Crypto::cn_slow_hash(work, data.data(), data.size(), hash);
      out.put(hash);
      return;
    }
    case 18: {
      const auto memory = in.get<uint32_t>();
      const auto data = in.rest();
      Crypto::Hash hash;
      Crypto::argon2d_slow_hash(work, data.data(), data.size(), memory, hash);
      out.put(hash);
      return;
    }
    case 19: {
      const auto message = in.get<Crypto::Hash>();
      const auto key = in.get<Crypto::PublicKey>();
      const auto signature = in.get<Crypto::Signature>();
      out.put<uint8_t>(Crypto::check_key(key) && Crypto::check_signature(message, key, signature));
      return;
    }
    case 20: {
      const auto which = in.get<uint8_t>();
      const auto data = in.rest();
      Crypto::Hash hash;
      const auto extra = which == 0 ? hash_extra_blake : which == 1 ? hash_extra_groestl : which == 2 ? hash_extra_jh : hash_extra_skein;
      extra(data.data(), data.size(), reinterpret_cast<char*>(&hash));
      out.put(hash);
      return;
    }
    case 23: {
      const auto bytes = in.rest();
      AccountPublicAddress address{};
      const bool isRight = currency.parseAccountAddressString(std::string(bytes.begin(), bytes.end()), address);
      out.put<uint8_t>(isRight);
      if (!isRight) return;
      out.put(address.spendPublicKey);
      out.put(address.viewPublicKey);
      return;
    }
    case 24: {
      Transaction tx;
      if (!fromBinaryArray(tx, in.rest())) throw std::runtime_error("a payment cannot be read");
      return out.put<uint8_t>(currency.isFusionTransaction(tx));
    }
    case 22: {
      const auto command = in.get<uint32_t>();
      const auto isAnswer = in.get<uint8_t>() != 0;
      return answerMessage(command, isAnswer, in.rest(), out);
    }
    case 21: {
      const auto difficulty = in.get<uint64_t>();
      Block block = Block{};
      if (!fromBinaryArray(block, in.rest())) return out.put<uint8_t>(0);
      Crypto::Hash hash;
      out.put<uint8_t>(1);
      out.put<uint8_t>(currency.checkProofOfWork(work, block, difficulty, hash));
      out.put(hash);
      return;
    }
  }
  throw std::runtime_error("unknown case " + std::to_string(kind));
}

std::vector<uint8_t> readFile(const char* name) {
  std::ifstream file(name, std::ios::binary);
  if (!file) throw std::runtime_error(std::string("cannot read ") + name);
  return {std::istreambuf_iterator<char>(file), {}};
}

// Right signatures as cases 16 and 19: rings of different sizes, then the same message signed by three owners of a shared coin
int makeSigned(const char* name) {
  std::ofstream file(name, std::ios::binary);
  const auto write = [&](uint8_t kind, const Out& out) {
    const uint32_t size = static_cast<uint32_t>(out.bytes.size());
    file.write(reinterpret_cast<const char*>(&kind), sizeof kind);
    file.write(reinterpret_cast<const char*>(&size), sizeof size);
    file.write(out.bytes.data(), size);
  };
  for (const uint32_t size : {1, 1, 2, 2, 3, 4, 5, 7, 10, 10, 13, 25}) {
    std::vector<Crypto::PublicKey> keys(size);
    std::vector<const Crypto::PublicKey*> ring;
    Crypto::SecretKey secret;
    const uint32_t mine = Crypto::rand<uint32_t>() % size;
    for (uint32_t i = 0; i < size; ++i) {
      Crypto::SecretKey other;
      Crypto::generate_keys(keys[i], other);
      if (i == mine) secret = other;
      ring.push_back(&keys[i]);
    }
    Crypto::KeyImage image;
    Crypto::generate_key_image(keys[mine], secret, image);
    const Crypto::Hash message = Crypto::rand<Crypto::Hash>();
    std::vector<Crypto::Signature> signatures(size);
    Crypto::generate_ring_signature(message, image, ring, secret, mine, signatures.data());
    Out out;
    out.put(size);
    out.put(message);
    out.put(image);
    for (const auto& key : keys) out.put(key);
    for (const auto& signature : signatures) out.put(signature);
    write(16, out);
  }
  const Crypto::Hash message = Crypto::rand<Crypto::Hash>();
  for (int i = 0; i < 3; ++i) {
    Crypto::PublicKey key;
    Crypto::SecretKey secret;
    Crypto::generate_keys(key, secret);
    Crypto::Signature signature;
    Crypto::generate_signature(message, key, secret, signature);
    Out out;
    out.put(message);
    out.put(key);
    out.put(signature);
    write(19, out);
  }
  return 0;
}

// script: u32 count of chains, each: u32 height of the fork, u32 count of steps, each: u8 1, block, u32 count of transactions, transactions; or
// u8 2, u32 count of blocks to take off. answers, for each step: u8 verdict, u32 count of blocks, hash of the last one
// The next block as the miner would get it. The keys in it are random and the time is its own, the rest has to be the same
void templateAnswer(check::Node& node, Out& out) {
  AccountPublicAddress to;
  Common::podFromHex("5866666666666666666666666666666666666666666666666666666666666666", to.spendPublicKey);
  to.viewPublicKey = to.spendPublicKey;
  Block block{};
  difficulty_type difficulty = 0;
  uint32_t height = 0;
  if (!node.node->get_block_template(block, to, difficulty, height, {})) throw std::runtime_error("no template");
  std::vector<std::string> hashes;
  for (const auto& hash : block.transactionHashes) hashes.push_back(Common::podToHex(hash));
  if (std::getenv("SOLDO_DUMP") != nullptr) {  // in the order of the block
    std::cout << "template";
    for (const auto& text : hashes) std::cout << ' ' << text.substr(0, 8);
    std::cout << std::endl;
  }
  std::sort(hashes.begin(), hashes.end());
  Out part;
  for (const auto& text : hashes) {
    Crypto::Hash hash;
    Common::podFromHex(text, hash);
    part.put(hash);
  }
  for (const auto& output : block.baseTransaction.outputs) part.put<uint64_t>(output.amount);
  part.put<uint64_t>(block.baseTransaction.unlockTime);
  part.put<uint64_t>(difficulty);
  part.put<uint32_t>(height);
  part.put<uint32_t>(static_cast<uint32_t>(getObjectBinarySize(block.baseTransaction)));
  part.put<uint8_t>(block.majorVersion);
  part.put(block.previousBlockHash);
  out.put(static_cast<uint8_t>(hashes.size()));
  out.put<uint32_t>(static_cast<uint32_t>(difficulty));
  out.put(Crypto::cn_fast_hash(part.bytes.data(), part.bytes.size()));
}

int chain(const char* scriptName, const char* answersName) {
  const auto script = readFile(scriptName);
  std::ofstream answers(answersName, std::ios::binary);
  In in{script.data(), script.data() + script.size()};
  const auto blob = [&] {
    const auto size = in.get<uint32_t>();
    const auto bytes = in.many<char>(size);
    return std::string(bytes.begin(), bytes.end());
  };
  const auto chains = in.get<uint32_t>();
  size_t steps = 0;
  for (uint32_t i = 0; i < chains; ++i) {
    const auto fork = in.get<uint32_t>();
    check::Node node("oracle" + std::to_string(i), true, fork);
    const auto count = in.get<uint32_t>();
    for (uint32_t k = 0; k < count; ++k, ++steps) {
      uint8_t verdict = 0;
      const auto operation = in.get<uint8_t>();
      if (operation == 3) {
        const std::string bytes = blob();
        tx_verification_context result{};
        node.node->handle_incoming_tx(Common::asBinaryArray(bytes), result, false);
        Out out;
        out.put<uint8_t>(result.m_added_to_pool ? 0 : result.m_tx_fee_too_small ? 4 : result.m_verification_failed ? 5 : 1);
        out.put<uint32_t>(static_cast<uint32_t>(node.pool()));
        out.put(Crypto::Hash{});
        answers.write(out.bytes.data(), out.bytes.size());
        continue;
      }
      if (operation == 4) {
        Out out;
        templateAnswer(node, out);
        // SOLDO_TRY=chain:step - find the work for this very block and give it to the same node
        const char* wanted = std::getenv("SOLDO_TRY");
        if (wanted != nullptr && wanted == std::to_string(i) + ":" + std::to_string(k)) {
          difficulty_type difficulty = 0;
          AccountPublicAddress to{generateKeyPair().publicKey, generateKeyPair().publicKey};
          Block block{};
          uint32_t height = 0;
          node.node->get_block_template(block, to, difficulty, height, {});
          check::prove(block, difficulty);
          const auto result = node.take(node.entry(block));
          std::cout << "its own block with " << block.transactionHashes.size() << " payments: " << (result.m_added_to_main_chain ? "taken" : "REFUSED") << std::endl;
          return 0;
        }
        answers.write(out.bytes.data(), out.bytes.size());
        continue;
      }
      if (operation == 2) {
        node.node->rollback(in.get<uint32_t>());
      } else {
        block_complete_entry entry;
        entry.block = blob();
        const auto transactions = in.get<uint32_t>();
        for (uint32_t t = 0; t < transactions; ++t) entry.txs.push_back(blob());
        try {
          const block_verification_context result = node.take(entry);
          // the order of TzVerdict: added, switched, branch, known, orphan, refused
          verdict = result.m_verification_failed ? 5 : result.m_already_exists ? 3 : result.m_marked_as_orphaned ? 4 : result.m_switched_to_alt_chain ? 1 :
            result.m_added_to_main_chain ? 0 : 2;
        } catch (const std::exception& e) {
          std::cout << "chain " << i << ", step " << k << ": exception " << e.what() << std::endl;
          verdict = 9;
        }
      }
      Out out;
      out.put(verdict);
      out.put<uint32_t>(node.height());
      out.put(node.tail());
      answers.write(out.bytes.data(), out.bytes.size());
    }
  }
  std::cout << "steps " << steps << std::endl;
  return 0;
}

// RINGCT. serializeRctSigPrunable() makes room for as many signatures as there are outputs, and then reads as many as there are inputs. A block
// whose root transaction has more inputs than outputs makes the node write past the end of the memory. Nothing has to be mined for that.
int ringct(size_t inputs) {
  Block block = Block{};
  block.majorVersion = BLOCK_MAJOR_VERSION_4;
  block.rootBlock.majorVersion = 1;
  block.rootBlock.transactionCount = 1;
  BinaryArray blob;
  const auto number = [&](uint64_t value) {
    for (; value >= 0x80; value >>= 7) blob.push_back(static_cast<uint8_t>(value | 0x80));
    blob.push_back(static_cast<uint8_t>(value));
  };
  const auto zeros = [&](size_t count) { blob.insert(blob.end(), count, 0); };
  number(4); number(0); zeros(32);                      // our header
  number(1); number(0); number(1); zeros(32); zeros(4); number(1);  // the root block with one transaction
  number(2); number(0);                                 // that transaction, of version 2
  number(inputs);
  for (size_t i = 0; i < inputs; ++i) { blob.push_back(0xff); number(1); }
  number(1); number(1); blob.push_back(2); zeros(32);   // one output
  number(35); blob.push_back(3); number(33); number(0); zeros(32);  // extra with the mark
  number(2); number(0);                                 // "simple" signatures, no fee
  zeros(inputs * 32 + 64 + 32);
  zeros(6176);
  zeros(inputs * (2 * 32 + 32));
  number(1); number(0); number(1); blob.push_back(0xff); number(1); number(0); number(0);  // our miner
  number(0);
  Block parsed = Block{};
  const bool ok = fromBinaryArray(parsed, blob);
  std::cout << "inputs " << inputs << ", outputs 1: parsed " << ok << ", bytes " << blob.size() << std::endl;
  return 0;
}

}  // namespace

int main(int argc, char** argv) {
  try {
    if (argc == 3 && std::string(argv[1]) == "ringct") return ringct(std::stoul(argv[2]));
    if (argc == 3 && std::string(argv[1]) == "make") return makeSigned(argv[2]);
    if (argc == 4 && std::string(argv[1]) == "chain") return chain(argv[2], argv[3]);
    if (argc != 3) throw std::runtime_error("oracle <cases file> <answers file>");
    Logging::LoggerGroup silent;
    const Currency live = CurrencyBuilder(silent).currency();
    const Currency test = CurrencyBuilder(silent).testnet(true).currency();
    Crypto::cn_context work;
    const AccountPublicAddress somebody{generateKeyPair().publicKey, generateKeyPair().publicKey};

    const auto cases = readFile(argv[1]);
    std::ofstream answers(argv[2], std::ios::binary);
    In in{cases.data(), cases.data() + cases.size()};
    size_t count = 0;
    while (in.at != in.end) {
      const uint8_t kind = in.get<uint8_t>();
      const uint32_t size = in.get<uint32_t>();
      if (size > static_cast<size_t>(in.end - in.at)) throw std::runtime_error("the file with cases is damaged");
      Out out;
      answer(kind & 0x7f, {in.at, in.at + size}, kind & 0x80 ? test : live, somebody, work, out);
      in.at += size;
      const uint32_t length = static_cast<uint32_t>(out.bytes.size());
      answers.write(reinterpret_cast<const char*>(&length), sizeof length);
      answers.write(out.bytes.data(), out.bytes.size());
      answers.flush();  // if the node falls, the file tells on what
      ++count;
    }
    std::cout << "answers " << count << std::endl;
    return 0;
  } catch (const std::exception& e) {
    std::cerr << "oracle: " << e.what() << '\n';
    return 1;
  }
}
