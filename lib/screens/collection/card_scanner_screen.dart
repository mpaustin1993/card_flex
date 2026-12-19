import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:io';
import 'package:card_flex/services/card_scanner_service.dart';
import 'package:card_flex/services/cardmarket_response_parser.dart';
import 'package:card_flex/services/cardmarket_price_extractor.dart';
import 'package:card_flex/services/image_quality_checker.dart';
import 'package:card_flex/screens/collection/camera_preview_widget.dart';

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
  bool _showCamera = false;
  File? _selectedImage;
  Map<String, dynamic>? _scannedCard;
  int? _selectedCandidateIndex;
  String? _selectedGradingCompany;
  String? _selectedGrade;

  Future<void> _processImage(String imagePath) async {
    try {
      // Light haptic feedback on image selection
      HapticFeedback.lightImpact();

      setState(() {
        _selectedImage = File(imagePath);
        _isProcessing = true;
        _scannedCard = null;
        _selectedGradingCompany = null;
        _selectedGrade = null;
        _showCamera = false; // Hide camera after capture
      });

      // Check image quality before processing
      final qualityResult = await ImageQualityChecker.checkQuality(imagePath);
      
      if (!qualityResult.isGoodQuality) {
        // Warning feedback for poor quality
        HapticFeedback.mediumImpact();
        
        if (mounted) {
          final shouldContinue = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Image Quality Warning'),
              content: Text(qualityResult.message),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Retake Photo'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Continue Anyway'),
                ),
              ],
            ),
          );
          
          if (shouldContinue != true) {
            setState(() {
              _selectedImage = null;
              _isProcessing = false;
              _showCamera = true; // Show camera again for retake
            });
            return;
          }
        }
      }

      // Process the image
      final cardData = await _scannerService.processCardImage(imagePath);

      setState(() {
        _scannedCard = cardData;
        _isProcessing = false;
      });

      if (cardData == null) {
        // Error feedback
        HapticFeedback.heavyImpact();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not process the image. Please try again.'),
              backgroundColor: Colors.orange,
            ),
          );
          setState(() {
            _selectedImage = null;
            _scannedCard = null;
          });
        }
      } else if (cardData['partialResult'] == true) {
        // Warning feedback for partial results
        HapticFeedback.mediumImpact();
      } else {
        // Success feedback
        HapticFeedback.mediumImpact();
      }
    } catch (e) {
      // Error feedback
      HapticFeedback.heavyImpact();
      setState(() {
        _isProcessing = false;
        _selectedImage = null;
        _scannedCard = null;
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

  Future<void> _pickFromGallery() async {
    try {
      final XFile? image = await _picker.pickImage(source: ImageSource.gallery);
      if (image != null) {
        await _processImage(image.path);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error selecting image: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _addCardToCollection() async {
    if (_scannedCard == null) return;

    try {
      // If multiple candidates were returned, require the user to select one.
      if (_scannedCard?['multipleCandidates'] == true) {
        if (_selectedCandidateIndex == null) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Please select a card from the candidates before adding.'),
                backgroundColor: Colors.orange,
              ),
            );
          }
          return;
        }

        final rawCandidate = (_scannedCard?['candidates'] as List).elementAt(_selectedCandidateIndex!) as Map<String, dynamic>;
        final candidate = Map<String, dynamic>.from(rawCandidate)
          ..['gradingCompany'] = _selectedGradingCompany
          ..['grade'] = _selectedGrade;
        final success = await _scannerService.addCandidateToCollection(candidate);
        
        // Haptic feedback for success/failure
        if (success) {
          HapticFeedback.mediumImpact();
        } else {
          HapticFeedback.heavyImpact();
        }
        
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
            _selectedCandidateIndex = null;
          });
          Navigator.pop(context, true);
        }
        return;
      }

      // Otherwise, if scanner produced a candidate, prefer using the scanner helper.
      final canAdd = _scannedCard?['canAddToCollection'] == true;
      final rawCandidate = _scannedCard?['cardToAdd'] as Map<String, dynamic>?;
      final candidate = rawCandidate != null
          ? (Map<String, dynamic>.from(rawCandidate)
              ..['gradingCompany'] = _selectedGradingCompany
              ..['grade'] = _selectedGrade)
          : null;

      if (canAdd && candidate != null) {
        final success = await _scannerService.addCandidateToCollection(candidate);
        
        // Haptic feedback for success/failure
        if (success) {
          HapticFeedback.mediumImpact();
        } else {
          HapticFeedback.heavyImpact();
        }
        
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
    // Show fullscreen camera preview
    if (_showCamera) {
      return Scaffold(
        body: CameraPreviewWidget(
          onCapture: _processImage,
          onCancel: () {
            setState(() {
              _showCamera = false;
            });
          },
        ),
      );
    }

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
                'Use the camera or select from gallery',
                style: TextStyle(color: Colors.grey[600]),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 32),
              ElevatedButton.icon(
                onPressed: () {
                  setState(() {
                    _showCamera = true;
                  });
                },
                icon: const Icon(Icons.camera),
                label: const Text('Open Camera'),
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.all(16),
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  foregroundColor: Colors.white,
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: _pickFromGallery,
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
              ] else if (_scannedCard != null && _scannedCard!['partialResult'] == true) ...[
                // Partial result: show what we could extract and offer retry
                Card(
                  color: Colors.orange.shade50,
                  child: Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.info_outline, color: Colors.orange.shade700),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _scannedCard!['message'] ?? 'Partial scan result',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.orange.shade800,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        if (_scannedCard!['name'] != null) ...[
                          Text(
                            'Detected name:',
                            style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                          ),
                          Text(
                            _scannedCard!['name'],
                            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 8),
                        ],
                        if (_scannedCard!['releaseYear'] != null) ...[
                          Text('Year: ${_scannedCard!['releaseYear']}',
                              style: TextStyle(color: Colors.grey[600])),
                        ],
                        if (_scannedCard!['illustrator'] != null) ...[
                          Text('Illustrator: ${_scannedCard!['illustrator']}',
                              style: TextStyle(color: Colors.grey[600])),
                        ],
                        if (_scannedCard!['expansionAmount'] != null) ...[
                          Text('Set size: ${_scannedCard!['expansionAmount']} cards',
                              style: TextStyle(color: Colors.grey[600])),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                ElevatedButton.icon(
                  onPressed: () {
                    setState(() {
                      _selectedImage = null;
                      _scannedCard = null;
                    });
                  },
                  icon: const Icon(Icons.refresh),
                  label: const Text('Try Again'),
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.all(16),
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Colors.white,
                  ),
                ),
              ] else if (_scannedCard != null) ...[
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // If Cardmarket returned matches, prefer showing their image (png)
                        if (_scannedCard!['cardmarketCards'] != null || _scannedCard!['multipleCandidates'] == true) ...[
                          (() {
                            // If we have multiple mapped candidates, prefer the selected
                            // candidate's image. Otherwise fall back to Cardmarket raw.
                            try {
                              if (_scannedCard!['multipleCandidates'] == true && _scannedCard!['candidates'] is List) {
                                final list = _scannedCard!['candidates'] as List;
                                final idx = _selectedCandidateIndex ?? 0;
                                if (idx < list.length) {
                                  final sel = list[idx] as Map<String, dynamic>;
                                  final imageUrl = sel['images']?['large'] ?? sel['images']?['small'];
                                  if (imageUrl != null && imageUrl.isNotEmpty) {
                                    return Padding(
                                      padding: const EdgeInsets.only(bottom: 8.0),
                                      child: SizedBox(
                                        width: double.infinity,
                                        height: 260,
                                        child: Image.network(
                                          imageUrl,
                                          fit: BoxFit.contain,
                                          errorBuilder: (context, error, stack) => const SizedBox.shrink(),
                                        ),
                                      ),
                                    );
                                  }
                                }
                              }

                              final cm = _scannedCard!['cardmarketCards'];
                              final first = CardmarketResponseParser.extractFirstCard(cm);
                              final imageUrl = first != null ? first['image'] as String? : null;
                              if (imageUrl != null && imageUrl.isNotEmpty) {
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 8.0),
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
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 6),

                        // Cardmarket-provided metadata (rarity + USD market price)
                        if (_scannedCard!['cardmarketCards'] != null || _scannedCard!['multipleCandidates'] == true)
                          StatefulBuilder(
                            builder: (context, setGradingState) {
                              try {
                                Map<String, dynamic>? first;
                                if (_scannedCard!['multipleCandidates'] == true && _scannedCard!['candidates'] is List) {
                                  final list = _scannedCard!['candidates'] as List;
                                  final idx = _selectedCandidateIndex ?? 0;
                                  if (idx < list.length) first = Map<String, dynamic>.from(list[idx]);
                                }
                                first ??= CardmarketResponseParser.extractFirstCard(_scannedCard!['cardmarketCards']);
                                final rarity = first != null ? (first['rarity']?.toString() ?? '') : '';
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

                                final rawPrice = CardmarketPriceExtractor.extractUsdPrice(first);
                                final gradedPrices = CardmarketPriceExtractor.extractGradedPrices(first);

                                final String displayPrice;
                                final String displayLabel;
                                if (_selectedGradingCompany != null &&
                                    _selectedGrade != null &&
                                    (gradedPrices[_selectedGradingCompany]?.containsKey(_selectedGrade) ?? false)) {
                                  displayPrice = CardmarketPriceExtractor.formatGradePrice(
                                    gradedPrices[_selectedGradingCompany]![_selectedGrade]!,
                                  );
                                  displayLabel = '${_selectedGradingCompany!.toUpperCase()} $_selectedGrade';
                                } else {
                                  displayPrice = rawPrice;
                                  displayLabel = 'Raw';
                                }

                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (seriesName != null && seriesName.isNotEmpty)
                                      Text(seriesName, style: TextStyle(color: Colors.grey[800], fontWeight: FontWeight.w600)),
                                    if (expansionName != null && expansionName.isNotEmpty)
                                      Text(expansionName, style: TextStyle(color: Colors.grey[600])),
                                    if (rarity.isNotEmpty)
                                      Text('Rarity: $rarity', style: TextStyle(color: Colors.grey[600])),
                                    if (displayPrice != 'Unavailable')
                                      Text('Market Price: $displayPrice ($displayLabel)', style: TextStyle(color: Colors.grey[600])),
                                    if (gradedPrices.isNotEmpty) ...[
                                      const SizedBox(height: 10),
                                      Row(
                                        children: [
                                          const Text(
                                            'Grading Company',
                                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                                          ),
                                          const Spacer(),
                                          if (_selectedGradingCompany != null)
                                            GestureDetector(
                                              onTap: () => setGradingState(() {
                                                _selectedGradingCompany = null;
                                                _selectedGrade = null;
                                              }),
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
                                        value: _selectedGradingCompany,
                                        hint: const Text('Select company', style: TextStyle(fontSize: 13)),
                                        isExpanded: true,
                                        isDense: true,
                                        items: gradedPrices.keys.map((company) {
                                          return DropdownMenuItem(
                                            value: company,
                                            child: Text(company.toUpperCase(), style: const TextStyle(fontSize: 13)),
                                          );
                                        }).toList(),
                                        onChanged: (company) => setGradingState(() {
                                          _selectedGradingCompany = company;
                                          _selectedGrade = null;
                                        }),
                                      ),
                                      if (_selectedGradingCompany != null && gradedPrices.containsKey(_selectedGradingCompany)) ...[
                                        const SizedBox(height: 6),
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 4,
                                          children: gradedPrices[_selectedGradingCompany]!.entries.map((e) {
                                            final selected = _selectedGrade == e.key;
                                            return ChoiceChip(
                                              label: Text(e.key),
                                              selected: selected,
                                              selectedColor: Theme.of(context).colorScheme.primaryContainer,
                                              onSelected: (_) => setGradingState(() {
                                                _selectedGrade = selected ? null : e.key;
                                              }),
                                              labelStyle: TextStyle(
                                                fontSize: 12,
                                                fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                                              ),
                                            );
                                          }).toList(),
                                        ),
                                      ],
                                    ],
                                  ],
                                );
                              } catch (_) {
                                return const SizedBox.shrink();
                              }
                            },
                          ),
                        // If multiple candidates available, show a horizontal selector
                        if (_scannedCard!['multipleCandidates'] == true && _scannedCard!['candidates'] is List) ...[
                          const SizedBox(height: 12),
                          const Text(
                            'Select your card:',
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 8),
                          SizedBox(
                            height: 240,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: (_scannedCard!['candidates'] as List).length,
                              separatorBuilder: (_, __) => const SizedBox(width: 10),
                              itemBuilder: (context, idx) {
                                final item = (_scannedCard!['candidates'] as List)[idx] as Map<String, dynamic>;
                                final img = item['images']?['large'] ?? item['images']?['small'] as String?;
                                final selected = _selectedCandidateIndex == idx;
                                return GestureDetector(
                                  onTap: () {
                                    setState(() {
                                      _selectedCandidateIndex = idx;
                                      _selectedGradingCompany = null;
                                      _selectedGrade = null;
                                    });
                                  },
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 200),
                                    width: 180,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(12),
                                      boxShadow: [
                                        BoxShadow(
                                          color: selected
                                            ? Theme.of(context).colorScheme.primary.withOpacity(0.4)
                                            : Colors.black12,
                                          blurRadius: selected ? 12 : 6,
                                          offset: const Offset(0, 3),
                                        ),
                                      ],
                                    ),
                                    child: Stack(
                                      children: [
                                        Container(
                                          decoration: BoxDecoration(
                                            border: Border.all(
                                              color: selected
                                                ? Theme.of(context).colorScheme.primary
                                                : Colors.grey.shade300,
                                              width: selected ? 3 : 1,
                                            ),
                                            borderRadius: BorderRadius.circular(12),
                                            color: Colors.white,
                                          ),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.stretch,
                                            children: [
                                              // Card image - show full card with contain
                                              Expanded(
                                                child: Padding(
                                                  padding: const EdgeInsets.all(6.0),
                                                  child: img != null && img.isNotEmpty
                                                    ? Image.network(
                                                        img,
                                                        fit: BoxFit.contain,
                                                        errorBuilder: (_, __, ___) => Container(
                                                          color: Colors.grey.shade200,
                                                          child: const Center(
                                                            child: Icon(Icons.error, size: 32, color: Colors.grey),
                                                          ),
                                                        ),
                                                      )
                                                    : Container(
                                                        color: Colors.grey.shade200,
                                                        child: const Center(
                                                          child: Icon(Icons.image_not_supported, size: 32, color: Colors.grey),
                                                        ),
                                                      ),
                                                ),
                                              ),
                                              // Metadata row at bottom
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 6.0),
                                                decoration: BoxDecoration(
                                                  color: Colors.grey.shade50,
                                                  borderRadius: const BorderRadius.vertical(bottom: Radius.circular(11)),
                                                ),
                                                child: Row(
                                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                  children: [
                                                    if (item['rarity'] != null)
                                                      Flexible(
                                                        child: Container(
                                                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                                          decoration: BoxDecoration(
                                                            color: Colors.amber.shade100,
                                                            borderRadius: BorderRadius.circular(4),
                                                          ),
                                                          child: Text(
                                                            item['rarity'].toString(),
                                                            maxLines: 1,
                                                            overflow: TextOverflow.ellipsis,
                                                            style: TextStyle(
                                                              fontSize: 9,
                                                              fontWeight: FontWeight.w600,
                                                              color: Colors.amber.shade900,
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                    if (item['set']?['name'] != null)
                                                      Flexible(
                                                        child: Text(
                                                          item['set']['name'].toString(),
                                                          maxLines: 1,
                                                          overflow: TextOverflow.ellipsis,
                                                          textAlign: TextAlign.right,
                                                          style: TextStyle(
                                                            fontSize: 9,
                                                            color: Colors.grey.shade700,
                                                          ),
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        // Selected checkmark overlay
                                        if (selected)
                                          Positioned(
                                            top: 6,
                                            right: 6,
                                            child: Container(
                                              padding: const EdgeInsets.all(3),
                                              decoration: BoxDecoration(
                                                color: Theme.of(context).colorScheme.primary,
                                                shape: BoxShape.circle,
                                                boxShadow: [
                                                  BoxShadow(
                                                    color: Colors.black.withOpacity(0.3),
                                                    blurRadius: 4,
                                                  ),
                                                ],
                                              ),
                                              child: const Icon(
                                                Icons.check,
                                                color: Colors.white,
                                                size: 16,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                ElevatedButton.icon(
                  onPressed: _addCardToCollection,
                  icon: const Icon(Icons.add, size: 20),
                  label: const Text('Add to Collection'),
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                    backgroundColor: Colors.green,
                    foregroundColor: Colors.white,
                  ),
                ),
                const SizedBox(height: 6),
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
