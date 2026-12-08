import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/blockchain_record.dart';
import '../utils/human_error.dart';
import 'auth_service.dart';

class BlockchainService {


  static const String medalContractAddress =
      '0xd3907914e96462C7B0EcC2fB1d1527585a008263';

  static const List<String> polygonAmoyRpcEndpoints = [
    'https://polygon-amoy-bor-rpc.publicnode.com',
    'https://rpc-amoy.polygon.technology',
    'https://polygon-amoy.drpc.org',
  ];

  static const String _genesisPrev =
      '0000000000000000000000000000000000000000000000000000000000000000';
  static const String _genesisTimestamp = '2026-01-01T00:00:00Z';
  static const String _genesisTitle = 'Global Virtual Race Genesis';

  // Judul lama yang dulu dipakai saat menghitung hash genesis (versi awal).
  // Dipertahankan agar ledger lama di HP tetap dianggap valid.
  static const String _legacyGenesisHashTitle =
      'Global Virtual Race Foundation Genesis Block';

  final List<Block> _chain = [];
  String? _loadedStorageKey;

  /// Selesai saat ledger sudah dimuat dari penyimpanan.
  /// Semua pemanggil yang butuh data rantai harus `await ready` dulu.
  late Future<void> ready;

  List<Block> get chain => List.unmodifiable(_chain);

  /// Jumlah medali (tanpa blok genesis).
  int get medalCount => _chain.where((b) => !b.isGenesis).length;

  // Singleton: semua BlockchainService() di app memakai satu instance yang sama,
  // sehingga rantai di memori tidak pernah berbeda antar layar.
  static final BlockchainService _instance = BlockchainService._internal();
  factory BlockchainService() => _instance;

  BlockchainService._internal() {
    ready = _initLedger();
  }

  // ───────────────────────── INIT / STORAGE ─────────────────────────

  Future<String> _getStorageKey() async {
    final uid = await AuthService().getCurrentUserId();
    return 'blockchain_ledger_v2_${uid ?? "default"}';
  }

  Future<void> _initLedger() async {
    final storageKey = await _getStorageKey();
    try {
      final prefs = await SharedPreferences.getInstance();
      var jsonList = prefs.getStringList(storageKey);

      // Migrasi jika key akun ini masih kosong, periksa data di key lama (sekali pakai)
      if (jsonList == null || jsonList.isEmpty) {
        final legacyList = prefs.getStringList('global_race_blockchain_ledger');
        if (legacyList != null && legacyList.isNotEmpty) {
          jsonList = legacyList;
          await prefs.setStringList(storageKey, legacyList);
          await prefs.remove('global_race_blockchain_ledger');
        }
      }

      if (jsonList != null && jsonList.isNotEmpty) {
        _chain.clear();
        for (final item in jsonList) {
          _chain.add(Block.fromJson(jsonDecode(item) as Map<String, dynamic>));
        }
        _loadedStorageKey = storageKey;
        return;
      }
    } catch (e) {
      debugPrint('Ledger rusak, membuat ulang dari genesis: $e');
    }

    _chain.clear();
    _chain.add(_createGenesisBlock());
    _loadedStorageKey = storageKey;
    await _saveLedger();
  }

  Future<void> _saveLedger() async {
    final storageKey = await _getStorageKey();
    final prefs = await SharedPreferences.getInstance();
    final jsonList = _chain.map((b) => jsonEncode(b.toJson())).toList();
    await prefs.setStringList(storageKey, jsonList);
  }

  /// Muat ulang buku besar ledger untuk user akun yang aktif
  Future<void> clearLedger() async {
    _chain.clear();
    _chain.add(_createGenesisBlock());
    _loadedStorageKey = await _getStorageKey();
    await _saveLedger();
  }

  void clearMemoryCache() {
    _chain.clear();
    _loadedStorageKey = null;
  }

  Future<void> reloadForUser() async {
    ready = _initLedger();
    await ready;
  }

  Block _createGenesisBlock() {
    final hash = Block.calculateHash(
      index: 0,
      timestamp: _genesisTimestamp,
      raceId: 'GENESIS-RACE',
      raceTitle: _genesisTitle,
      participantName: 'Satoshi Runner',
      distanceKm: 0.0,
      durationSeconds: 0,
      stepsCount: 0,
      avgSpeedKmh: 0.0,
      previousHash: _genesisPrev,
    );

    return Block(
      index: 0,
      timestamp: _genesisTimestamp,
      raceId: 'GENESIS-RACE',
      raceTitle: _genesisTitle,
      participantName: 'Satoshi Runner',
      distanceKm: 0.0,
      durationSeconds: 0,
      stepsCount: 0,
      avgSpeedKmh: 0.0,
      previousHash: _genesisPrev,
      hash: hash,
    );
  }

  // ───────────────────────── QUERY ─────────────────────────

  /// Blok pada index tertentu, atau null (belum dimuat / tidak ada).
  Block? blockAt(int index) {
    if (index < 0 || index >= _chain.length) return null;
    return _chain[index];
  }

  /// Medali yang sudah dicetak untuk race + peserta ini, atau null.
  Block? blockForRace(String raceId, String participantName) {
    for (final b in _chain) {
      if (!b.isGenesis &&
          b.raceId == raceId &&
          b.participantName == participantName) {
        return b;
      }
    }
    return null;
  }

  // ───────────────────────── MINT ─────────────────────────

  /// Mencetak medali. Idempotent: jika race + peserta ini sudah punya medali,
  /// blok yang ada dikembalikan (tidak ada duplikat).
  Future<Block> mintMedalBlock({
    required String raceId,
    required String raceTitle,
    required String participantName,
    required double distanceKm,
    required int durationSeconds,
    required int stepsCount,
    required double avgSpeedKmh,
  }) async {
    await ready; // pastikan ledger sudah dimuat
    final currentKey = await _getStorageKey();
    if (_loadedStorageKey != currentKey) {
      await reloadForUser();
    }

    // Bagian di bawah ini sengaja tanpa `await` sampai _chain.add(...),
    // supaya dua mint bersamaan tidak bisa menghasilkan index yang sama.
    final existing = blockForRace(raceId, participantName);
    if (existing != null) return existing;

    final previousBlock = _chain.last;
    final timestamp = DateTime.now().toUtc().toIso8601String();
    final index = _chain.length;

    final hash = Block.calculateHash(
      index: index,
      timestamp: timestamp,
      raceId: raceId,
      raceTitle: raceTitle,
      participantName: participantName,
      distanceKm: distanceKm,
      durationSeconds: durationSeconds,
      stepsCount: stepsCount,
      avgSpeedKmh: avgSpeedKmh,
      previousHash: previousBlock.hash,
    );

    final newBlock = Block(
      index: index,
      timestamp: timestamp,
      raceId: raceId,
      raceTitle: raceTitle,
      participantName: participantName,
      distanceKm: distanceKm,
      durationSeconds: durationSeconds,
      stepsCount: stepsCount,
      avgSpeedKmh: avgSpeedKmh,
      previousHash: previousBlock.hash,
      hash: hash,
    );

    _chain.add(newBlock);
    await _saveLedger();
    return newBlock;
  }

  // ───────────────────────── VALIDASI ─────────────────────────

  bool _genesisHashOk(Block b) {
    String h(String title) => Block.calculateHash(
          index: b.index,
          timestamp: b.timestamp,
          raceId: b.raceId,
          raceTitle: title,
          participantName: b.participantName,
          distanceKm: b.distanceKm,
          durationSeconds: b.durationSeconds,
          stepsCount: b.stepsCount,
          avgSpeedKmh: b.avgSpeedKmh,
          previousHash: b.previousHash,
        );
    return b.hash == h(b.raceTitle) || b.hash == h(_legacyGenesisHashTitle);
  }

  /// Index blok pertama yang rusak, atau null jika seluruh rantai valid.
  int? findInvalidBlockIndex() {
    if (_chain.isEmpty) return 0;

    for (var i = 0; i < _chain.length; i++) {
      final current = _chain[i];

      // Urutan index harus berurutan tanpa celah
      if (current.index != i) return i;

      if (i == 0) {
        if (current.previousHash != _genesisPrev || !_genesisHashOk(current)) {
          return 0;
        }
        continue;
      }

      final recalculated = Block.calculateHash(
        index: current.index,
        timestamp: current.timestamp,
        raceId: current.raceId,
        raceTitle: current.raceTitle,
        participantName: current.participantName,
        distanceKm: current.distanceKm,
        durationSeconds: current.durationSeconds,
        stepsCount: current.stepsCount,
        avgSpeedKmh: current.avgSpeedKmh,
        previousHash: current.previousHash,
      );

      if (current.hash != recalculated) return i; // isi blok diubah
      if (current.previousHash != _chain[i - 1].hash) return i; // rantai putus
    }
    return null;
  }

  bool verifyLedgerIntegrity() => findInvalidBlockIndex() == null;

  /// Mint medali ke Polygon Amoy on-chain via backend relayer gasless
  Future<Map<String, dynamic>?> mintToPolygonOnline(Block block) async {
    final urlsToTry = AuthService.localCandidates;
    String lastErr = 'Server backend tidak dapat dijangkau';

    for (final base in urlsToTry) {
      try {
        final uri = Uri.parse('$base/api/blockchain/mint');
        final response = await http.post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'participantName': block.participantName,
            'raceId': block.raceId,
            'raceTitle': block.raceTitle,
            'distanceKm': block.distanceKm,
            'durationSeconds': block.durationSeconds,
            'avgSpeedKmh': block.avgSpeedKmh,
            'tier': block.tier,
            'localBlockHash': block.hash,
          }),
        ).timeout(const Duration(seconds: 40));

        if (response.statusCode == 200) {
          final data = jsonDecode(response.body);
          final txHash = data['txHash'] as String?;
          final alreadyMinted = data['alreadyMinted'] == true;
          if (data['success'] == true && (txHash != null || alreadyMinted)) {
            final scanUrl = (data['polygonscanUrl'] as String?) ??
                (txHash != null
                    ? 'https://amoy.polygonscan.com/tx/$txHash'
                    : 'https://amoy.polygonscan.com/address/$medalContractAddress');

            // Perbarui blok di dalam ledger memori & lokal
            final idx = _chain.indexWhere((b) => b.hash == block.hash);
            if (idx != -1) {
              _chain[idx] = _chain[idx].copyWith(
                polygonTxHash: txHash ?? _chain[idx].polygonTxHash,
                polygonscanUrl: scanUrl,
              );
              await _saveLedger();
            }

            return {
              'success': true,
              'alreadyMinted': alreadyMinted,
              'txHash': txHash,
              'polygonscanUrl': scanUrl,
            };
          } else {
            lastErr = data['message'] ?? 'Respons server tidak valid';
            break;
          }
        } else {
          try {
            final data = jsonDecode(response.body);
            lastErr = data['message'] ?? 'HTTP ${response.statusCode}';
          } catch (_) {
            lastErr = 'HTTP ${response.statusCode}';
          }
          if (response.statusCode != 404) {
            break;
          }
        }
      } catch (e) {
        lastErr = HumanError.toMessage(e, defaultMessage: 'Server backend tidak dapat dijangkau.');
        debugPrint('[BlockchainService] mintToPolygonOnline error on $base: $e');
      }
    }
    return {
      'success': false,
      'error': lastErr,
    };
  }

  /// Membuat ABI hex call untuk fungsi smart contract:
  /// isHashMinted(string hash) view returns (bool)
  /// Selector: 0x64545487
  static String encodeIsHashMintedCall(String hash) {
    const selector = '0x64545487';
    final bytes = utf8.encode(hash);
    const offsetHex = '0000000000000000000000000000000000000000000000000000000000000020';
    final lenHex = bytes.length.toRadixString(16).padLeft(64, '0');
    final dataHex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final remainder = dataHex.length % 64;
    final padding = remainder == 0 ? '' : '0' * (64 - remainder);
    return '$selector$offsetHex$lenHex$dataHex$padding';
  }

  /// Memverifikasi keaslian medali secara langsung ke smart contract Polygon Amoy
  /// via eth_call RPC publik tanpa memerlukan server lokal.
  Future<Map<String, dynamic>> verifyHashOnPolygon(String hashSha256) async {
    final cleanHash = hashSha256.trim();
    if (cleanHash.isEmpty) {
      return {'success': false, 'isMinted': false, 'error': 'Hash tidak valid'};
    }

    final callData = encodeIsHashMintedCall(cleanHash);
    String lastErr = 'Tidak dapat menghubungi RPC Polygon Amoy';

    for (final rpcUrl in polygonAmoyRpcEndpoints) {
      try {
        final uri = Uri.parse(rpcUrl);
        final payload = jsonEncode({
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'eth_call',
          'params': [
            {
              'to': medalContractAddress,
              'data': callData,
            },
            'latest',
          ],
        });

        final response = await http.post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: payload,
        ).timeout(const Duration(seconds: 8));

        if (response.statusCode == 200) {
          final resJson = jsonDecode(response.body);
          if (resJson['error'] != null) {
            lastErr = resJson['error']?['message'] ?? 'RPC error';
            continue;
          }

          final resultStr = resJson['result']?.toString() ?? '';
          final isMinted = resultStr.endsWith('1');

          // Jika terbukti minted, periksa apakah ada blok di memori yang perlu disinkronkan link explorer-nya
          if (isMinted) {
            final idx = _chain.indexWhere((b) => b.hash.toLowerCase() == cleanHash.toLowerCase());
            if (idx != -1 && (_chain[idx].polygonscanUrl == null || _chain[idx].polygonscanUrl!.isEmpty)) {
              _chain[idx] = _chain[idx].copyWith(
                polygonscanUrl: 'https://amoy.polygonscan.com/address/$medalContractAddress',
              );
              await _saveLedger();
            }
          }

          return {
            'success': true,
            'isMinted': isMinted,
            'contractAddress': medalContractAddress,
            'contractUrl': 'https://amoy.polygonscan.com/address/$medalContractAddress',
            'rpcUsed': rpcUrl,
          };
        }
      } catch (e) {
        lastErr = HumanError.toMessage(e, defaultMessage: 'Koneksi ke jaringan Polygon Amoy terputus.');
        debugPrint('[BlockchainService] verifyHashOnPolygon error on $rpcUrl: $e');
      }
    }

    return {
      'success': false,
      'isMinted': false,
      'contractAddress': medalContractAddress,
      'error': lastErr,
    };
  }

}
