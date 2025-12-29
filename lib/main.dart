import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'services/cardmarket_client.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'firebase_options.dart';
import 'login.dart';
import 'screens/card_scanner_screen.dart';
import 'services/firestore_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await dotenv.load();

  // Diagnostic: check where the RapidAPI key comes from (bundled .env vs --dart-define)
  final envKey = dotenv.env['RAPIDAPI_KEY'];
  const defineKey = String.fromEnvironment('RAPIDAPI_KEY');
  if (envKey != null && envKey.isNotEmpty) {
    print('DEBUG RAPIDAPI_KEY loaded from bundled .env');
  } else if (defineKey.isNotEmpty) {
    print('DEBUG RAPIDAPI_KEY loaded from --dart-define');
  } else {
    print('DEBUG RAPIDAPI_KEY not found; Cardmarket client will be disabled');
  }

  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  FirebaseAuth.instance.authStateChanges().listen((user) {
    print('DEBUG authStateChanges uid=${user?.uid}');
  });
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  // This widget is the root of your application.
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Card Flex',
      theme: ThemeData(
        // This is the theme of your application.
        //
        // TRY THIS: Try running your application with "flutter run". You'll see
        // the application has a purple toolbar. Then, without quitting the app,
        // try changing the seedColor in the colorScheme below to Colors.green
        // and then invoke "hot reload" (save your changes or press the "hot
        // reload" button in a Flutter-supported IDE, or press "r" if you used
        // the command line to start the app).
        //
        // Notice that the counter didn't reset back to zero; the application
        // state is not lost during the reload. To reset the state, use hot
        // restart instead.
        //
        // This works for code too, not just values: Most code changes can be
        // tested with just a hot reload.
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF2196F3), // Material Blue
          primary: const Color(0xFF2196F3), // Material Blue
          secondary: const Color(0xFF3B4CCA), // Pokemon blue
          tertiary: const Color(0xFFCC0000), // Pokemon red
        ),
        useMaterial3: true,
      ),
      home: const Login(),
      debugShowCheckedModeBanner: false,
    );
  }
}

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key, required this.title});

  // This widget is the home page of your application. It is stateful, meaning
  // that it has a State object (defined below) that contains fields that affect
  // how it looks.

  // This class is the configuration for the state. It holds the values (in this
  // case the title) provided by the parent (in this case the App widget) and
  // used by the build method of the State. Fields in a Widget subclass are
  // always marked "final".

  final String title;

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> {
  final FirestoreService _firestoreService = FirestoreService();
  CardmarketClient? _cardmarketClient;

  @override
  void initState() {
    super.initState();
    final dotKey = dotenv.env['RAPIDAPI_KEY'];
    const defineKey = String.fromEnvironment('RAPIDAPI_KEY');
    final key = (dotKey != null && dotKey.isNotEmpty) ? dotKey : (defineKey.isNotEmpty ? defineKey : null);
    _cardmarketClient = key != null ? CardmarketClient(apiKey: key) : null;
  }

  Future<void> _navigateToScanner() async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const CardScannerScreen(),
      ),
    );

    // Refresh if card was added
    if (result == true && mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.menu),
            onSelected: (value) async {
              if (value == 'signout') {
                await FirebaseAuth.instance.signOut();
                if (context.mounted) {
                  Navigator.pushReplacement(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const Login(),
                    ),
                  );
                }
              }
            },
            itemBuilder: (BuildContext context) => [
              const PopupMenuItem<String>(
                value: 'signout',
                child: Row(
                  children: [
                    Icon(Icons.logout),
                    SizedBox(width: 8),
                    Text('Sign Out'),
                  ],
                ),
              ),
            ],
          ),
        ],
        title: Text(widget.title),
      ),
      body: StreamBuilder(
        stream: _firestoreService.getUserCards(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError) {
            return Center(child: Text('Error: ${snapshot.error}'));
          }

          final cards = snapshot.data?.docs ?? [];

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
                // Fetch latest pricing from Cardmarket by cardId (if client available)
                String price = 'N/A';
                Map<String, dynamic>? pricingData;

                if (_cardmarketClient != null && cardId.isNotEmpty) {
                  try {
                    final resp = await _cardmarketClient!.searchCards(cardId, limit: 5);
                    dynamic firstCard;
                    if (resp is List && resp.isNotEmpty) {
                      firstCard = resp[0];
                    } else if (resp is Map) {
                      if (resp['data'] is List && (resp['data'] as List).isNotEmpty) {
                        firstCard = resp['data'][0];
                      } else if (resp['cards'] is List && (resp['cards'] as List).isNotEmpty) {
                        firstCard = resp['cards'][0];
                      } else {
                        firstCard = resp;
                      }
                    }

                    if (firstCard is Map<String, dynamic>) {
                      pricingData = Map<String, dynamic>.from(firstCard);

                      if (pricingData['prices'] is Map) {
                        final prices = pricingData['prices'] as Map;

                        // Prefer USD market price from tcg_player if present
                        dynamic tcgPlayer = prices['tcg_player'] ?? prices['tcgplayer'] ?? prices['tcg-player'];
                        if (tcgPlayer is Map) {
                          // market_price is the USD market price in example JSON
                          final mp = tcgPlayer['market_price'] ?? tcgPlayer['marketPrice'] ?? tcgPlayer['marketprice'];
                          if (mp != null) {
                            price = mp.toString();
                          } else {
                            final mid = tcgPlayer['mid_price'] ?? tcgPlayer['midPrice'] ?? tcgPlayer['midprice'];
                            if (mid != null) price = mid.toString();
                          }
                        }

                        // Fallback: if no tcg_player USD price, try other known fields
                        if (price == 'N/A') {
                          // cardmarket prices (often EUR) or generic price fields
                          final cardmarket = prices['cardmarket'];
                          if (cardmarket is Map) {
                            final candidate = cardmarket['lowest_near_mint'] ?? cardmarket['30d_average'] ?? cardmarket['7d_average'];
                            if (candidate != null) price = candidate.toString();
                          }

                          // Generic fallbacks
                          if (price == 'N/A') {
                            final candidate = prices['avg'] ?? prices['average'] ?? prices['current'] ?? prices['median'] ?? prices['low'];
                            if (candidate != null) price = candidate.toString();
                          }
                        }
                      } else if (pricingData['price'] != null) {
                        price = pricingData['price'].toString();
                      } else if (pricingData['avg_price'] != null) {
                        price = pricingData['avg_price'].toString();
                      } else {
                        price = 'N/A';
                      }
                    }
                  } catch (e) {
                    price = 'Unavailable';
                  }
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
                                    errorBuilder: (context, error, stackTrace) =>
                                        const Icon(Icons.error),
                                  ),
                                ),
                              ),
                            ),
                          _buildDetailRow('Name', card['name'] ?? 'Unknown'),
                          _buildDetailRow('Set', _getSetName(card['set'])),
                          _buildDetailRow('Rarity', card['rarity'] ?? 'Not available'),
                          _buildDetailRow('Type', (card['types'] as List?)?.join(', ') ?? 'N/A'),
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
                    Stack(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(12),
                            ),
                            child: card['imageUrl'] != null
                                ? Image.network(
                                    card['imageUrl'],
                                    fit: BoxFit.cover,
                                    loadingBuilder:
                                        (context, child, loadingProgress) {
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
                        ),
                        Positioned(
                          top: 4,
                          right: 4,
                          child: IconButton(
                            icon: const Icon(Icons.delete, color: Colors.red),
                            onPressed: _deleteCard,
                            style: IconButton.styleFrom(
                              backgroundColor: Colors.white70,
                            ),
                          ),
                        ),
                      ],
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
                                                await _firestoreService
                                                    .updateCardQuantity(cardId, quantity - 1);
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
                                          await _firestoreService
                                              .updateCardQuantity(cardId, quantity + 1);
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
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _navigateToScanner,
        tooltip: 'Scan Card',
        backgroundColor: Theme.of(context).colorScheme.tertiary,
        child: const Icon(Icons.add_a_photo, color: Colors.white),
      ),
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

  String _getSetName(dynamic setField) {
    if (setField == null) return 'Unknown';
    if (setField is String) return setField;
    if (setField is Map) return setField['name']?.toString() ?? 'Unknown';
    return 'Unknown';
  }
}
