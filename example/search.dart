import 'package:thiings_image_search/thiings_image_search.dart';

void main() async {
  final results = await searchThiingsImages('cat', limit: 5);

  for (final image in results) {
    print('${image.name}: ${image.imageUrl}');
  }
}
