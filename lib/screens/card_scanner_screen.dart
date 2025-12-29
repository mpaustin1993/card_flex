import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:io';
import '../services/card_scanner_service.dart';

class CardScannerScreen extends StatefulWidget {
  const CardScannerScreen({super.key});

  @override
  State<CardScannerScreen> createState() => _CardScannerScreenState();
}

class _CardScannerScreenState extends State<CardScannerScreen> {
  final CardScannerService _scannerService = CardScannerService();
  // FirestoreService is no longer used here; additions go through the scanner helper.
  final ImagePicker _picker = ImagePicker();
  
  bool _isProcessing = false;
  File? _selectedImage;
  Map<String, dynamic>? _scannedCard;

  Future<void> _pickImage(ImageSource source) async {
    try {
      final XFile? image = await _picker.pickImage(source: source);
      
      if (image == null) return;

      setState(() {
        _selectedImage = File(image.path);
        _isProcessing = true;
        _scannedCard = null;
      });

      // Process the image
      final cardData = await _scannerService.processCardImage(image.path);

      setState(() {
        _scannedCard = cardData;
        _isProcessing = false;
      });

      if (cardData == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not identify the card. Please try again.'),
              backgroundColor: Colors.orange,
            ),
          );
        }
      }
    } catch (e) {
      setState(() {
        _isProcessing = false;
      });
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _addCardToCollection() async {
    if (_scannedCard == null) return;

    try {
      // If scanner produced a candidate, prefer using the scanner helper.
      final canAdd = _scannedCard?['canAddToCollection'] == true;
      final candidate = _scannedCard?['cardToAdd'] as Map<String, dynamic>?;

      if (canAdd && candidate != null) {
        final success = await _scannerService.addCandidateToCollection(candidate);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(success ? 'Card added to your collection!' : 'Failed to add card'),
              backgroundColor: success ? Colors.green : Colors.red,
            ),
          );
        }

        if (success && mounted) {
          setState(() {
            _selectedImage = null;
            _scannedCard = null;
          });
          Navigator.pop(context, true);
        }

        return;
      }

      // No fallback: if there's no Cardmarket candidate exposed by the
      // scanner, inform the user and ask them to rescan or add manually.
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No card candidate available to add. Try rescanning or add manually.'),
            backgroundColor: Colors.orange,
          ),
        );
      }
      return;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to add card: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _scannerService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan Card'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_selectedImage == null) ...[
              const Icon(
                Icons.camera_alt,
                size: 100,
                color: Colors.grey,
              ),
              const SizedBox(height: 24),
              const Text(
                'Scan a Pokemon Card',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                'Take a photo or select from gallery',
                style: TextStyle(color: Colors.grey[600]),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 32),
              ElevatedButton.icon(
                onPressed: () => _pickImage(ImageSource.camera),
                icon: const Icon(Icons.camera),
                label: const Text('Take Photo'),
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.all(16),
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  foregroundColor: Colors.white,
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () => _pickImage(ImageSource.gallery),
                icon: const Icon(Icons.photo_library),
                label: const Text('Choose from Gallery'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.all(16),
                ),
              ),
            ] else ...[
              if (_isProcessing) ...[
                const Center(
                  child: Column(
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 16),
                      Text('Scanning card...'),
                    ],
                  ),
                ),
              ] else if (_scannedCard != null) ...[
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // If Cardmarket returned matches, prefer showing their image (png)
                        if (_scannedCard!['cardmarketCards'] != null) ...[
                          (() {
                            final cm = _scannedCard!['cardmarketCards'];
                            try {
                              final first = (cm['data'] as List).isNotEmpty ? (cm['data'] as List)[0] : null;
                              final imageUrl = first != null ? first['image'] as String? : null;
                              if (imageUrl != null && imageUrl.isNotEmpty) {
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 12.0),
                                  child: SizedBox(
                                    width: double.infinity,
                                    height: 320,
                                    child: Image.network(
                                      imageUrl,
                                      fit: BoxFit.contain,
                                      errorBuilder: (context, error, stack) => const SizedBox.shrink(),
                                    ),
                                  ),
                                );
                              }
                            } catch (_) {}
                            return const SizedBox.shrink();
                          })(),
                        ],

                        Text(
                          _scannedCard!['name'] ?? 'Unknown',
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),

                        // Cardmarket-provided metadata (rarity + USD market price)
                        if (_scannedCard!['cardmarketCards'] != null) ...[
                          (() {
                            final cm = _scannedCard!['cardmarketCards'];
                            try {
                              final first = (cm['data'] as List).isNotEmpty ? (cm['data'] as List)[0] as Map<String, dynamic> : null;
                              final rarity = first != null ? (first['rarity']?.toString() ?? '') : '';
                              // Extract series and expansion names
                              String? seriesName;
                              String? expansionName;
                              try {
                                seriesName = first?['episode']?['series']?['name'] as String?;
                                seriesName ??= first?['series']?['name'] as String?;
                                expansionName = first?['episode']?['name'] as String?;
                                expansionName ??= first?['set']?['name'] as String?;
                              } catch (_) {
                                seriesName = null;
                                expansionName = null;
                              }

                              double? usd;
                              try {
                                final mp = first?['prices']?['tcg_player']?['market_price'];
                                if (mp is num) usd = mp.toDouble();
                                else if (mp is String) usd = double.tryParse(mp);
                              } catch (_) {
                                usd = null;
                              }

                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (seriesName != null && seriesName.isNotEmpty)
                                    Text(seriesName, style: TextStyle(color: Colors.grey[800], fontWeight: FontWeight.w600)),
                                  if (expansionName != null && expansionName.isNotEmpty)
                                    Text(expansionName, style: TextStyle(color: Colors.grey[700])),
                                  if (rarity.isNotEmpty)
                                    Text('Rarity: $rarity', style: TextStyle(color: Colors.grey[700])),
                                  if (usd != null)
                                    Text('Market Price: \$${usd.toStringAsFixed(2)}', style: TextStyle(color: Colors.grey[700])),
                                ],
                              );
                            } catch (_) {
                              return const SizedBox.shrink();
                            }
                          })(),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                ElevatedButton.icon(
                  onPressed: _addCardToCollection,
                  icon: const Icon(Icons.add),
                  label: const Text('Add to Collection'),
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.all(16),
                    backgroundColor: Colors.green,
                    foregroundColor: Colors.white,
                  ),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () {
                    setState(() {
                      _selectedImage = null;
                      _scannedCard = null;
                    });
                  },
                  child: const Text('Scan Another Card'),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
