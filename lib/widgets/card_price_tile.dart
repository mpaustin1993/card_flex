import 'package:flutter/material.dart';
import 'package:card_flex/services/cardmarket_client.dart';
import 'package:card_flex/services/cardmarket_price_extractor.dart';
import 'package:card_flex/services/price_cache.dart';

String gradeLabel(String? gradingCompany, String? grade) {
  if (gradingCompany == null || grade == null) return 'Raw';
  return '${gradingCompany.toUpperCase()} $grade';
}

class CardPriceTile extends StatelessWidget {
  final String baseCardId;
  final String? gradingCompany;
  final String? grade;
  final CardmarketClient? cardmarketClient;

  const CardPriceTile({
    super.key,
    required this.baseCardId,
    required this.gradingCompany,
    required this.grade,
    required this.cardmarketClient,
  });

  @override
  Widget build(BuildContext context) {
    final isGraded = gradingCompany != null && grade != null;
    final label = gradeLabel(gradingCompany, grade);

    return FutureBuilder<String>(
      future: PriceCache.instance.getPrice(baseCardId, cardmarketClient),
      builder: (context, snapshot) {
        String priceStr = '';
        if (snapshot.connectionState == ConnectionState.done && snapshot.hasData) {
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
                  label,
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
    );
  }
}
