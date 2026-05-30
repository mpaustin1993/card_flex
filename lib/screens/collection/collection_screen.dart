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
          final ids = cards.map((d) {
            final data = d.data() as Map<String, dynamic>;
            return (data['cardId'] as String?) ?? d.id;
          }).toList();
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
            childAspectRatio: 0.60,
            crossAxisSpacing: 16,
            mainAxisSpacing: 16,
          ),
          itemCount: cards.length,
          itemBuilder: (context, index) {
            final card = cards[index].data() as Map<String, dynamic>;
            final cardId = cards[index].id;
            final quantity = card['quantity'] ?? 1;
            final gradingCompany = card['gradingCompany'] as String?;
            final grade = card['grade'] as String?;
            final isGraded = gradingCompany != null && grade != null;
            // Graded cards use a composite doc ID — use the stored base card ID for price lookups.
            final baseCardId = (card['cardId'] as String?) ?? cardId;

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
              String rawPrice = 'N/A';

              try {
                rawPrice = await PriceCache.instance.getPrice(baseCardId, _cardmarketClient);
              } catch (e, st) {
                Logger.error('Price lookup failed for cardId=$baseCardId: $e\n$st');
                rawPrice = 'Unavailable';
              }

              final gradedPrices = PriceCache.instance.getGradedPrices(baseCardId);

              await showDialog(
                context: context,
                builder: (context) {
                  String? selectedCompany = card['gradingCompany'] as String?;
                  String? selectedGrade = card['grade'] as String?;
                  int dialogQuantity = quantity;

                  return StatefulBuilder(
                    builder: (context, setDialogState) {
                      final String displayPrice;
                      final String displayLabel;
                      if (selectedCompany != null &&
                          selectedGrade != null &&
                          (gradedPrices[selectedCompany]?.containsKey(selectedGrade) ?? false)) {
                        displayPrice = CardmarketPriceExtractor.formatGradePrice(
                          gradedPrices[selectedCompany]![selectedGrade]!,
                        );
                        displayLabel = '${selectedCompany!.toUpperCase()} $selectedGrade';
                      } else {
                        displayPrice = rawPrice;
                        displayLabel = 'Raw';
                      }

                      return AlertDialog(
                        titlePadding: const EdgeInsets.fromLTRB(16, 12, 12, 0),
                        title: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            GestureDetector(
                              onTap: () => Navigator.pop(context),
                              child: Container(
                                padding: const EdgeInsets.all(3),
                                decoration: BoxDecoration(
                                  color: Colors.grey.shade300,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(Icons.close, size: 14, color: Colors.black87),
                              ),
                            ),
                          ],
                        ),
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
                              if (_isValidValue(displayPrice))
                                _buildDetailRow(
                                  'Market Price',
                                  '$displayPrice ($displayLabel)',
                                ),
                              if (gradedPrices.isNotEmpty) ...[
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    const Text(
                                      'Grading Company',
                                      style: TextStyle(fontWeight: FontWeight.bold),
                                    ),
                                    const Spacer(),
                                    if (selectedCompany != null)
                                      GestureDetector(
                                        onTap: () {
                                          setDialogState(() {
                                            selectedCompany = null;
                                            selectedGrade = null;
                                          });
                                          _firestoreService.updateCardGrade(cardId, null, null);
                                        },
                                        child: Container(
                                          padding: const EdgeInsets.all(3),
                                          decoration: BoxDecoration(
                                            color: Colors.grey.shade300,
                                            shape: BoxShape.circle,
                                          ),
                                          child: const Icon(Icons.close, size: 14, color: Colors.black87),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                DropdownButton<String>(
                                  value: selectedCompany,
                                  hint: const Text('Select company', style: TextStyle(fontSize: 13)),
                                  isExpanded: true,
                                  isDense: true,
                                  items: gradedPrices.keys.map((company) {
                                    return DropdownMenuItem(
                                      value: company,
                                      child: Text(company.toUpperCase(), style: const TextStyle(fontSize: 13)),
                                    );
                                  }).toList(),
                                  onChanged: (company) => setDialogState(() {
                                    selectedCompany = company;
                                    selectedGrade = null;
                                  }),
                                ),
                                if (selectedCompany != null && gradedPrices.containsKey(selectedCompany)) ...[
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    children: gradedPrices[selectedCompany]!.entries.map((e) {
                                      final isSelected = selectedGrade == e.key;
                                      return ChoiceChip(
                                        label: Text(e.key),
                                        selected: isSelected,
                                        selectedColor: Theme.of(context).colorScheme.primaryContainer,
                                        onSelected: (_) {
                                          final newGrade = isSelected ? null : e.key;
                                          setDialogState(() => selectedGrade = newGrade);
                                          _firestoreService.updateCardGrade(
                                            cardId,
                                            newGrade != null ? selectedCompany : null,
                                            newGrade,
                                          );
                                        },
                                        labelStyle: TextStyle(
                                          fontSize: 12,
                                          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                                        ),
                                      );
                                    }).toList(),
                                  ),
                                ],
                              ],
                              if (selectedCompany == null) ...[
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text('Quantity', style: TextStyle(fontWeight: FontWeight.bold)),
                                    Row(
                                      children: [
                                        SizedBox(
                                          width: 30,
                                          height: 30,
                                          child: IconButton(
                                            padding: EdgeInsets.zero,
                                            icon: const Icon(Icons.remove, size: 16),
                                            onPressed: dialogQuantity > 1
                                                ? () async {
                                                    setDialogState(() => dialogQuantity--);
                                                    try {
                                                      await _firestoreService.updateCardQuantity(cardId, dialogQuantity);
                                                    } catch (_) {}
                                                  }
                                                : null,
                                            style: IconButton.styleFrom(backgroundColor: Colors.grey[200]),
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.symmetric(horizontal: 10),
                                          child: Text('$dialogQuantity', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                                        ),
                                        SizedBox(
                                          width: 30,
                                          height: 30,
                                          child: IconButton(
                                            padding: EdgeInsets.zero,
                                            icon: const Icon(Icons.add, size: 16),
                                            onPressed: () async {
                                              setDialogState(() => dialogQuantity++);
                                              try {
                                                await _firestoreService.updateCardQuantity(cardId, dialogQuantity);
                                              } catch (_) {}
                                            },
                                            style: IconButton.styleFrom(backgroundColor: Colors.grey[200]),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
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
                          // Bottom-left quantity badge for raw cards with qty > 1
                          if (!isGraded && quantity > 1)
                            Positioned(
                              bottom: 6,
                              left: 6,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.black54,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  '×$quantity',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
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
                      padding: const EdgeInsets.fromLTRB(8.0, 0.0, 8.0, 6.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            card['name'] ?? 'Unknown',
                            textHeightBehavior: const TextHeightBehavior(
                              applyHeightToFirstAscent: false,
                            ),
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
                          FutureBuilder<String>(
                            future: PriceCache.instance.getPrice(baseCardId, _cardmarketClient),
                            builder: (context, snapshot) {
                              final gradeLabel = _getGradeLabel(gradingCompany, grade);
                              String priceStr = '';
                              if (snapshot.connectionState == ConnectionState.done &&
                                  snapshot.hasData) {
                                final rawPrice = snapshot.data!;
                                if (rawPrice != 'Unavailable' && rawPrice != 'N/A') {
                                  if (isGraded) {
                                    final gradedPrices = PriceCache.instance.getGradedPrices(baseCardId);
                                    final gradedEntry = gradedPrices[gradingCompany]?[grade];
                                    priceStr = gradedEntry != null
                                        ? CardmarketPriceExtractor.formatGradePrice(gradedEntry)
                                        : rawPrice;
                                  } else {
                                    priceStr = rawPrice;
                                  }
                                }
                              }
                              return Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: isGraded
                                            ? Theme.of(context).colorScheme.primaryContainer
                                            : Colors.grey.shade200,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        gradeLabel,
                                        style: TextStyle(
                                          fontSize: 9,
                                          fontWeight: FontWeight.w600,
                                          color: isGraded
                                              ? Theme.of(context).colorScheme.onPrimaryContainer
                                              : Colors.grey[600],
                                        ),
                                      ),
                                    ),
                                    if (priceStr.isNotEmpty)
                                      Text(
                                        priceStr,
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                          color: Theme.of(context).colorScheme.primary,
                                        ),
                                      ),
                                  ],
                                ),
                              );
                            },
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

  String _getGradeLabel(dynamic gradingCompany, dynamic grade) {
    if (gradingCompany == null || grade == null) return 'Raw';
    return '${gradingCompany.toString().toUpperCase()} $grade';
  }

  String _getSetName(dynamic setField) {
    if (setField == null) return 'Unknown';
    if (setField is String) return setField;
    if (setField is Map) return setField['name']?.toString() ?? 'Unknown';
    return 'Unknown';
  }
}
