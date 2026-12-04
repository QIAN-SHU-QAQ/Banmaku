import 'package:flutter/material.dart';

import '../../providers/favorite_tracking_provider.dart';

typedef FavoriteChoice = ({FavoriteStatus? status, bool remove});

Future<FavoriteChoice?> chooseFavoriteStatus(
  BuildContext context, {
  FavoriteStatus? current,
  bool canRemove = false,
}) => showDialog<FavoriteChoice>(
  context: context,
  builder:
      (context) => SimpleDialog(
        title: Text(canRemove ? '管理收藏' : '加入收藏'),
        children: [
          for (final status in FavoriteStatus.values)
            SimpleDialogOption(
              onPressed:
                  () => Navigator.pop(context, (status: status, remove: false)),
              child: Row(
                children: [
                  Expanded(child: Text(status.label)),
                  if (current == status) const Icon(Icons.check, size: 18),
                ],
              ),
            ),
          if (canRemove) ...[
            const Divider(),
            SimpleDialogOption(
              onPressed: () async {
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder:
                      (context) => AlertDialog(
                        title: const Text('移除收藏'),
                        content: const Text('确定移除这部作品的收藏？'),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context, false),
                            child: const Text('取消'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(context, true),
                            child: const Text('移除'),
                          ),
                        ],
                      ),
                );
                if (confirmed == true && context.mounted) {
                  Navigator.pop(context, (status: null, remove: true));
                }
              },
              child: Text(
                '取消收藏',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ],
        ],
      ),
);
