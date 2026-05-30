import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:card_flex/services/logger.dart';

class FirestoreService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;

  /// Add a card to user's collection.
  /// Graded cards (gradingCompany + grade set) get their own document so that
  /// a PSA 10 and a raw copy of the same card appear as separate entries.
  /// Raw cards share a document keyed by cardId and increment quantity.
  Future<void> addCardToCollection(Map<String, dynamic> cardData) async {
    final userId = _auth.currentUser?.uid;
    Logger.debug('Firestore addCardToCollection currentUser uid: $userId');
    if (userId == null) throw Exception('User not authenticated');

    final cardId = cardData['id'] as String;
    final gradingCompany = cardData['gradingCompany'] as String?;
    final grade = cardData['grade'] as String?;
    final isGraded = gradingCompany != null && grade != null;

    // Graded cards use a composite doc ID; raw cards use the base card ID.
    final String docId;
    if (isGraded) {
      final safeCompany = gradingCompany.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '_');
      final safeGrade = grade.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '_');
      docId = '${cardId}_${safeCompany}_$safeGrade';
    } else {
      docId = cardId;
    }

    final cardRef = _firestore
        .collection('users')
        .doc(userId)
        .collection('cards')
        .doc(docId);

    final doc = await cardRef.get();

    if (doc.exists) {
      if (isGraded) {
        // Graded slabs are unique — just refresh the timestamp.
        await cardRef.update({'lastAdded': FieldValue.serverTimestamp()});
      } else {
        await cardRef.update({
          'quantity': FieldValue.increment(1),
          'lastAdded': FieldValue.serverTimestamp(),
        });
      }
    } else {
      await cardRef.set({
        'cardId': cardId,
        'name': cardData['name'],
        'imageUrl': cardData['images']?['small'],
        'imageUrlLarge': cardData['images']?['large'],
        'set': cardData['set']?['name'],
        'setId': cardData['set']?['id'],
        'rarity': cardData['rarity'],
        'types': cardData['types'],
        'hp': cardData['hp'],
        'supertype': cardData['supertype'],
        'subtypes': cardData['subtypes'],
        'quantity': 1,
        'gradingCompany': gradingCompany,
        'grade': grade,
        'addedAt': FieldValue.serverTimestamp(),
        'lastAdded': FieldValue.serverTimestamp(),
      });
    }
  }

  /// Get user's card collection
  Stream<QuerySnapshot> getUserCards() {
    final userId = _auth.currentUser?.uid;
    Logger.debug('Firestore getUserCards currentUser uid: $userId');
    if (userId == null) throw Exception('User not authenticated');

    return _firestore
        .collection('users')
        .doc(userId)
        .collection('cards')
        .orderBy('lastAdded', descending: true)
        .snapshots();
  }

  /// Get specific card details
  Future<DocumentSnapshot> getCard(String cardId) {
    final userId = _auth.currentUser?.uid;
    if (userId == null) throw Exception('User not authenticated');

    return _firestore
        .collection('users')
        .doc(userId)
        .collection('cards')
        .doc(cardId)
        .get();
  }

  /// Query the `expansions` collection for a document matching
  /// the provided `releaseYear` and `expansionAmount`.
  /// Returns the first matching document or `null` if none found.
  Future<DocumentSnapshot?> getExpansionByYearAndAmount(
      int releaseYear, int expansionAmount) async {
    // Query by expansion size first (indexed). Firestore doesn't support
    // substring matching on fields, so fetch candidates and check
    // `released_at` locally for flexibility (int, String, Timestamp, List).
      // First try matching by printed total (more specific), then fall back
      // to the total cards field if no results.
      var query = await _firestore
          .collection('expansions')
          .where('cards_printed_total', isEqualTo: expansionAmount)
          .get();

      if (query.docs.isEmpty) {
        query = await _firestore
            .collection('expansions')
            .where('cards_total', isEqualTo: expansionAmount)
            .get();
      }

    for (final doc in query.docs) {
      final data = doc.data() as Map<String, dynamic>;
      final releasedAt = data['released_at'];

      if (releasedAt == null) continue;

      // Numeric year stored as int
      if (releasedAt is int) {
        if (releasedAt == releaseYear) return doc;
        continue;
      }

      // Firestore Timestamp
      if (releasedAt is Timestamp) {
        if (releasedAt.toDate().year == releaseYear) return doc;
        continue;
      }

      // String that may contain the year (e.g. "May 1999")
      if (releasedAt is String) {
        if (releasedAt.contains(releaseYear.toString())) return doc;
        continue;
      }

      // Lists/arrays (e.g., ['1999', 1999])
      if (releasedAt is List) {
        if (releasedAt.contains(releaseYear)) return doc;
        if (releasedAt.any((e) => e.toString().contains(releaseYear.toString()))) return doc;
        continue;
      }
    }

    return null;
  }

  /// Remove card from collection
  Future<void> removeCard(String cardId) {
    final userId = _auth.currentUser?.uid;
    if (userId == null) throw Exception('User not authenticated');

    return _firestore
        .collection('users')
        .doc(userId)
        .collection('cards')
        .doc(cardId)
        .delete();
  }

  /// Update the grading company and grade for a card. Pass nulls to reset to Raw.
  Future<void> updateCardGrade(String cardId, String? gradingCompany, String? grade) {
    final userId = _auth.currentUser?.uid;
    if (userId == null) throw Exception('User not authenticated');

    return _firestore
        .collection('users')
        .doc(userId)
        .collection('cards')
        .doc(cardId)
        .update({'gradingCompany': gradingCompany, 'grade': grade});
  }

  /// Update card quantity
  Future<void> updateCardQuantity(String cardId, int quantity) {
    final userId = _auth.currentUser?.uid;
    if (userId == null) throw Exception('User not authenticated');

    if (quantity <= 0) {
      return removeCard(cardId);
    }

    return _firestore
        .collection('users')
        .doc(userId)
        .collection('cards')
        .doc(cardId)
        .update({'quantity': quantity});
  }

  /// Get total card count
  Future<int> getTotalCardCount() async {
    final userId = _auth.currentUser?.uid;
    if (userId == null) throw Exception('User not authenticated');

    final snapshot = await _firestore
        .collection('users')
        .doc(userId)
        .collection('cards')
        .get();

    int total = 0;
    for (var doc in snapshot.docs) {
      total += (doc.data()['quantity'] as int?) ?? 1;
    }

    return total;
  }

  /// Save a paired device record under the user's document.
  Future<void> savePairedDevice(String deviceId, String name) async {
    final userId = _auth.currentUser?.uid;
    if (userId == null) throw Exception('User not authenticated');

    final docRef = _firestore
        .collection('users')
        .doc(userId)
        .collection('devices')
        .doc(deviceId);

    await docRef.set({
      'deviceId': deviceId,
      'name': name,
      'savedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  /// Persist the currently assigned connected card id for a device.
  /// If [cardId] is null the field will be set to null (cleared).
  Future<void> saveConnectedCardForDevice(String deviceId, String? cardId) async {
    final userId = _auth.currentUser?.uid;
    if (userId == null) throw Exception('User not authenticated');

    final docRef = _firestore
        .collection('users')
        .doc(userId)
        .collection('devices')
        .doc(deviceId);

    await docRef.set({
      'connectedCardId': cardId,
      'connectedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  /// Read the connected card id for the given device, or null if none.
  Future<String?> getConnectedCardForDevice(String deviceId) async {
    final userId = _auth.currentUser?.uid;
    if (userId == null) throw Exception('User not authenticated');

    final doc = await _firestore
        .collection('users')
        .doc(userId)
        .collection('devices')
        .doc(deviceId)
        .get();

    if (!doc.exists) return null;
    final data = doc.data() as Map<String, dynamic>?;
    return data == null ? null : (data['connectedCardId'] as String?);
  }

  /// Lookup an artist document by its display `name` and return the
  /// document id if found, or null otherwise.
  Future<String?> getArtistIdByName(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;

    try {
      // First try exact match on `name` field
      var query = await _firestore
          .collection('artists')
          .where('name', isEqualTo: trimmed)
          .limit(1)
          .get();

      if (query.docs.isNotEmpty) {
        final id = query.docs.first.id;
        Logger.info('getArtistIdByName exact match: name=$trimmed id=$id');
        return id;
      }

      // If an indexed lowercase name field exists, try that
      final lower = trimmed.toLowerCase();
      query = await _firestore
          .collection('artists')
          .where('name_lower', isEqualTo: lower)
          .limit(1)
          .get();

      if (query.docs.isNotEmpty) {
        final id = query.docs.first.id;
        Logger.info('getArtistIdByName lower match: name_lower=$lower id=$id');
        return id;
      }

      // As a last resort, fetch a small snapshot and compare locally
      // (this may be heavier depending on collection size).
      final all = await _firestore.collection('artists').get();
      for (final doc in all.docs) {
        final data = doc.data();
        final n = (data['name'] ?? '').toString();
        if (n.toLowerCase() == lower) {
          Logger.info('getArtistIdByName local compare match: name=$n id=${doc.id}');
          return doc.id;
        }
      }
    } catch (e) {
      Logger.debug('getArtistIdByName failed: $e');
    }

    return null;
  }

  /// Remove a paired device record.
  Future<void> removePairedDevice(String deviceId) async {
    final userId = _auth.currentUser?.uid;
    if (userId == null) throw Exception('User not authenticated');

    final docRef = _firestore
        .collection('users')
        .doc(userId)
        .collection('devices')
        .doc(deviceId);

    await docRef.delete();
  }

  /// Stream of the user's saved devices collection snapshots.
  Stream<QuerySnapshot> getPairedDevicesStream() {
    final userId = _auth.currentUser?.uid;
    if (userId == null) throw Exception('User not authenticated');

    return _firestore
        .collection('users')
        .doc(userId)
        .collection('devices')
        .orderBy('savedAt', descending: true)
        .snapshots();
  }

  /// Get user preferences document reference
  DocumentReference _getUserPrefsDoc() {
    final userId = _auth.currentUser?.uid;
    if (userId == null) throw Exception('User not authenticated');
    return _firestore.collection('users').doc(userId).collection('settings').doc('preferences');
  }

  /// Get auto-reconnect preference (defaults to true)
  Future<bool> getAutoReconnectEnabled() async {
    try {
      final doc = await _getUserPrefsDoc().get();
      if (!doc.exists) return true; // Default to enabled
      final data = doc.data() as Map<String, dynamic>?;
      return (data?['autoReconnect'] as bool?) ?? true;
    } catch (e) {
      Logger.debug('Failed to get auto-reconnect preference: $e');
      return true; // Default to enabled on error
    }
  }

  /// Set auto-reconnect preference
  Future<void> setAutoReconnectEnabled(bool enabled) async {
    try {
      await _getUserPrefsDoc().set({
        'autoReconnect': enabled,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      Logger.debug('Failed to set auto-reconnect preference: $e');
      rethrow;
    }
  }

  /// Stream of auto-reconnect preference changes
  Stream<bool> getAutoReconnectStream() {
    return _getUserPrefsDoc().snapshots().map((doc) {
      if (!doc.exists) return true; // Default to enabled
      final data = doc.data() as Map<String, dynamic>?;
      return (data?['autoReconnect'] as bool?) ?? true;
    });
  }
}
