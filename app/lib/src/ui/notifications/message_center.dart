/// 应用内消息通知中心：收纳后台识别、翻译跳过、导入结果等系统通知，
/// 替代全宽底部 SnackBar 遮挡界面的提示方式。
library;

import 'package:flutter/material.dart';
import 'package:vsasr_app/src/ui/theme/apple_glass.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

enum AppMessageLevel { info, success, warning, error }

class AppMessageItem {
  AppMessageItem({
    required this.id,
    required this.title,
    required this.body,
    required this.level,
    required this.createdAt,
    this.read = false,
  });

  final String id;
  final String title;
  final String body;
  final AppMessageLevel level;
  final DateTime createdAt;
  bool read;
}

class AppMessageCenter extends ChangeNotifier {
  final List<AppMessageItem> _messages = <AppMessageItem>[];
  int _seq = 0;

  List<AppMessageItem> get messages => List<AppMessageItem>.unmodifiable(_messages);
  int get unreadCount => _messages.where((AppMessageItem m) => !m.read).length;

  void push({
    required String title,
    required String body,
    AppMessageLevel level = AppMessageLevel.info,
  }) {
    _seq++;
    _messages.insert(
      0,
      AppMessageItem(
        id: 'msg-$_seq',
        title: title,
        body: body,
        level: level,
        createdAt: DateTime.now(),
      ),
    );
    if (_messages.length > 50) {
      _messages.removeRange(50, _messages.length);
    }
    notifyListeners();
  }

  void markAllRead() {
    bool changed = false;
    for (final AppMessageItem m in _messages) {
      if (!m.read) {
        m.read = true;
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  void clear() {
    if (_messages.isEmpty) return;
    _messages.clear();
    notifyListeners();
  }
}

class MessageCenterButton extends StatelessWidget {
  const MessageCenterButton({
    super.key,
    required this.center,
    this.iconSize = 18,
  });

  final AppMessageCenter center;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: center,
      builder: (BuildContext context, Widget? _) {
        final int unread = center.unreadCount;
        return IconButton(
          key: const Key('messageCenterButton'),
          tooltip: unread > 0 ? '消息通知（$unread 条未读）' : '消息通知',
          onPressed: () {
            center.markAllRead();
            showDialog<void>(
              context: context,
              builder: (BuildContext ctx) => _MessageCenterDialog(center: center),
            );
          },
          icon: Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              Icon(
                unread > 0
                    ? Icons.notifications_active_outlined
                    : Icons.notifications_none_rounded,
                size: iconSize,
                color: unread > 0
                    ? StudioColors.primary
                    : StudioColors.warmTextTertiary,
              ),
              if (unread > 0)
                Positioned(
                  right: -3,
                  top: -3,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    decoration: BoxDecoration(
                      color: StudioColors.primary,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    constraints: const BoxConstraints(minWidth: 14, minHeight: 14),
                    child: Text(
                      unread > 99 ? '99+' : '$unread',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        color: StudioColors.onPrimary,
                        height: 1.1,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _MessageCenterDialog extends StatelessWidget {
  const _MessageCenterDialog({required this.center});

  final AppMessageCenter center;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 520),
        child: AppleGlassSurface(
          borderRadius: BorderRadius.circular(16),
          elevated: true,
          blurSigma: 26,
          padding: const EdgeInsets.all(16),
          child: ListenableBuilder(
            listenable: center,
            builder: (BuildContext context, Widget? _) {
              final List<AppMessageItem> items = center.messages;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(
                        Icons.notifications_none_rounded,
                        size: 18,
                        color: StudioColors.primary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '消息通知',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: StudioColors.textPrimary,
                        ),
                      ),
                      const Spacer(),
                      if (items.isNotEmpty)
                        TextButton(
                          onPressed: center.clear,
                          child: const Text('清空', style: TextStyle(fontSize: 12)),
                        ),
                      IconButton(
                        tooltip: '关闭',
                        icon: Icon(
                          Icons.close_rounded,
                          size: 16,
                          color: StudioColors.warmTextTertiary,
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  Divider(color: StudioColors.glassBorder, height: 12),
                  if (items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 48),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.inbox_outlined,
                            size: 36,
                            color: StudioColors.warmTextFaint,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '暂无消息通知',
                            style: TextStyle(
                              fontSize: 13,
                              color: StudioColors.warmTextTertiary,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: items.length,
                        separatorBuilder: (_, _) =>
                            Divider(color: StudioColors.glassBorder, height: 1),
                        itemBuilder: (BuildContext context, int index) {
                          final AppMessageItem item = items[index];
                          final (IconData icon, Color color) = switch (item.level) {
                            AppMessageLevel.success => (
                                Icons.check_circle_outline_rounded,
                                StudioColors.successText,
                              ),
                            AppMessageLevel.warning => (
                                Icons.info_outline_rounded,
                                StudioColors.primary,
                              ),
                            AppMessageLevel.error => (
                                Icons.error_outline_rounded,
                                StudioColors.errorText,
                              ),
                            AppMessageLevel.info => (
                                Icons.notifications_none_rounded,
                                StudioColors.warmTextTertiary,
                              ),
                          };
                          final String hh =
                              item.createdAt.hour.toString().padLeft(2, '0');
                          final String mm =
                              item.createdAt.minute.toString().padLeft(2, '0');
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Icon(icon, size: 16, color: color),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Row(
                                        children: <Widget>[
                                          Expanded(
                                            child: Text(
                                              item.title,
                                              style: TextStyle(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w700,
                                                color: StudioColors.textPrimary,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            '$hh:$mm',
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontFamily: 'monospace',
                                              color: StudioColors.warmTextFaint,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        item.body,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: StudioColors.warmTextSecondary,
                                          height: 1.35,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
