import 'package:flutter/material.dart';
import 'package:card_flex/services/firestore_service.dart';
import 'package:card_flex/services/cardmarket_client.dart';
import 'package:card_flex/services/cardmarket_response_parser.dart';
import 'package:card_flex/services/cardmarket_price_extractor.dart';
import 'package:card_flex/services/logger.dart';
import 'package:card_flex/services/price_cache.dart';
import 'package:firebase_auth/firebase_auth.dart';

class CollectionScreen extends StatefulWidget {
  const CollectionScreen({super.key, this.cardmarketClient});

  final CardmarketClient? cardmarketClient;

  @override
  State<CollectionScreen> createState() => _CollectionScreenState();
}

class _CollectionScreenState extends State<CollectionScreen> {
  final FirestoreService _firestoreService = FirestoreService();
  CardmarketClient? get _cardmarketClient => widget.cardmarketClient;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder(
      stream: _firestoreService.getUserCards(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }

        if (snapshot.hasError) {
          return Center(child: Text('Error: ${snapshot.error}'));
        }

        final cards = snapshot.data?.docs ?? [];

        // Prefetch prices for visible cards in background
        try {
          final ids = cards.map((d) => d.id as String).toList();
          PriceCache.instance.prefetch(ids, _cardmarketClient);
        } catch (e, st) {
          Logger.debug('Prefetch failed: $e\n$st');
        }

        if (cards.isEmpty) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.catching_pokemon,
                  size: 100,
                  color: Colors.grey,
                ),
                const SizedBox(height: 24),
                const Text(
                  'No cards yet!',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(
                  'Tap the + button to scan your first card',
                  style: TextStyle(color: Colors.grey[600]),
                ),
              ],
            ),
          );
        }

        return GridView.builder(
          padding: const EdgeInsets.all(16),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            childAspectRatio: 0.58,
            crossAxisSpacing: 16,
            mainAxisSpacing: 16,
          ),
          itemCount: cards.length,
          itemBuilder: (context, index) {
            final card = cards[index].data() as Map<String, dynamic>;
            final cardId = cards[index].id;
            final quantity = card['quantity'] ?? 1;

            Future<void> _deleteCard() async {
              final confirm = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Delete Card'),
                  content: Text('Remove ${card['name'] ?? 'this card'} from your collection?'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancel'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Delete', style: TextStyle(color: Colors.red)),
                    ),
                  ],
                ),
              );

              if (confirm == true && mounted) {
                try {
                  await _firestoreService.removeCard(cardId);
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Card deleted from collection'),
                        backgroundColor: Colors.green,
                      ),
                    );
                  }
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Failed to delete card: $e'),
                        backgroundColor: Colors.red,
                      ),
                    );
                  }
                }
              }
            }

            Future<void> _showCardDetail() async {
              String price = 'N/A';

              try {
                price = await PriceCache.instance.getPrice(cardId, _cardmarketClient);
              } catch (e, st) {
                Logger.error('Price lookup failed for cardId=$cardId: $e\n$st');
                price = 'Unavailable';
              }

              await showDialog(
                context: context,
                builder: (context) => AlertDialog(
                  content: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (card['imageUrl'] != null)
                          Center(
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 16.0),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.network(
                                  card['imageUrl']!,
                                  height: 300,
                                  fit: BoxFit.cover,
                                  errorBuilder: (context, error, stackTrace) => const Icon(Icons.error),
                                ),
                              ),
                            ),
                          ),
                        if (_isValidValue(card['name']))
                          _buildDetailRow('Name', card['name']),
                        if (_isValidValue(_getSetName(card['set'])))
                          _buildDetailRow('Set', _getSetName(card['set'])),
                        if (_isValidValue(card['rarity']))
                          _buildDetailRow('Rarity', card['rarity']),
                        if (_isValidValue(price))
                          _buildDetailRow('Price', price),
                        _buildDetailRow('Quantity', 'x$quantity'),
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              );
            }

            return GestureDetector(
              onTap: _showCardDetail,
              child: Card(
                elevation: 4,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Stack(
                        children: [
                          ClipRRect(
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(12),
                            ),
                            child: card['imageUrl'] != null
                                ? Image.network(
                                    card['imageUrl'],
                                    fit: BoxFit.cover,
                                    loadingBuilder: (context, child, loadingProgress) {
                                      if (loadingProgress == null) return child;
                                      return const Center(
                                        child: CircularProgressIndicator(),
                                      );
                                    },
                                    errorBuilder: (context, error, stackTrace) {
                                      return const Icon(Icons.error);
                                    },
                                  )
                                : const Icon(Icons.image_not_supported),
                          ),
                          // Top-right delete button overlay
                          Positioned(
                            top: 6,
                            right: 6,
                            child: SizedBox(
                              width: 36,
                              height: 36,
                              child: IconButton(
                                padding: EdgeInsets.zero,
                                icon: const Icon(Icons.delete_outline, size: 18, color: Colors.white),
                                onPressed: () async {
                                  await _deleteCard();
                                },
                                style: IconButton.styleFrom(
                                  backgroundColor: Colors.black45,
                                  shape: const CircleBorder(),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8.0, 4.0, 8.0, 8.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            card['name'] ?? 'Unknown',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            card['set'] ?? 'Set Unknown',
                            style: TextStyle(
                              fontWeight: FontWeight.normal,
                              fontSize: 10,
                              color: Colors.grey[600],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          SizedBox(height: 4),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: Theme.of(context).colorScheme.primary,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  'x$quantity',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              Row(
                                children: [
                                  SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: IconButton(
                                      padding: EdgeInsets.zero,
                                      icon: const Icon(Icons.remove, size: 14),
                                      onPressed: quantity > 1
                                          ? () async {
                                              try {
                                                await _firestoreService.updateCardQuantity(cardId, quantity - 1);
                                              } catch (e) {
                                                if (mounted) {
                                                  ScaffoldMessenger.of(context).showSnackBar(
                                                    SnackBar(
                                                      content: Text('Error updating quantity: $e'),
                                                      backgroundColor: Colors.red,
                                                    ),
                                                  );
                                                }
                                              }
                                            }
                                          : null,
                                      style: IconButton.styleFrom(
                                        backgroundColor: Colors.grey[300],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 2),
                                  SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: IconButton(
                                      padding: EdgeInsets.zero,
                                      icon: const Icon(Icons.add, size: 14),
                                      onPressed: () async {
                                        try {
                                          await _firestoreService.updateCardQuantity(cardId, quantity + 1);
                                        } catch (e) {
                                          if (mounted) {
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              SnackBar(
                                                content: Text('Error updating quantity: $e'),
                                                backgroundColor: Colors.red,
                                              ),
                                            );
                                          }
                                        }
                                      },
                                      style: IconButton.styleFrom(
                                        backgroundColor: Colors.grey[300],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildDetailRow(String label, String? value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          Text(value ?? 'N/A'),
        ],
      ),
    );
  }

  bool _isValidValue(String? value) {
    if (value == null || value.isEmpty) return false;
    final invalid = ['n/a', 'unavailable', 'unknown', 'not available'];
    return !invalid.contains(value.toLowerCase());
  }

  String _getSetName(dynamic setField) {
    if (setField == null) return 'Unknown';
    if (setField is String) return setField;
    if (setField is Map) return setField['name']?.toString() ?? 'Unknown';
    return 'Unknown';
  }
}
