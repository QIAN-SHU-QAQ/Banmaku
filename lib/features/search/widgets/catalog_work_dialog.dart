import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../models/video_model.dart';

Future<void> showCatalogWork(BuildContext context, VideoModel work) async {
  await context.push(
    '/detail/${Uri.encodeComponent(work.id)}?catalog=1',
    extra: work,
  );
}

void openSourceSearch(
  BuildContext context,
  String keyword, {
  bool fromCatalog = false,
}) {
  var query = keyword.trim();
  if (fromCatalog) {
    // Some sources concatenate Chinese season labels. Keep Latin word spaces.
    query = catalogSourceKeyword(query);
  }
  context.push(
    Uri(
      path: '/search',
      queryParameters: {
        'mode': 'source',
        if (fromCatalog) 'from': 'catalog',
        if (query.isNotEmpty) 'q': query,
      },
    ).toString(),
  );
}

String catalogSourceKeyword(String title) => title.trim().replaceAll(
  RegExp(r'(?<=[\u3400-\u9fff])\s+(?=[\u3400-\u9fff])'),
  '',
);
