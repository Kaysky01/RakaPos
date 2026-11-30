import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class AppBreadcrumb extends StatelessWidget {
  final List<BreadcrumbItem> items;

  const AppBreadcrumb({
    Key? key,
    required this.items,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        OutlinedButton.icon(
          onPressed: () => context.canPop() ? context.pop() : context.go('/katalog'),
          icon: const Icon(Icons.arrow_back, size: 18),
          label: const Text('Kembali'),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Row(
            children: items
                .asMap()
                .entries
                .expand((entry) sync* {
                  if (entry.key > 0) {
                    yield Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        '/',
                        style: TextStyle(color: Colors.grey[400]),
                      ),
                    );
                  }
                  yield InkWell(
                    onTap: entry.value.onTap,
                    child: Text(
                      entry.value.label,
                      style: TextStyle(
                        fontSize: 14,
                        color: entry.key == items.length - 1
                            ? Colors.grey[700]
                            : Colors.grey[500],
                        fontWeight: entry.key == items.length - 1
                            ? FontWeight.w600
                            : FontWeight.normal,
                      ),
                    ),
                  );
                })
                .toList(),
          ),
        ),
      ],
    );
  }
}

class BreadcrumbItem {
  final String label;
  final VoidCallback? onTap;

  const BreadcrumbItem({
    required this.label,
    this.onTap,
  });
}
