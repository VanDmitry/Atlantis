import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../config/theme.dart';
import '../models/message.dart';

class MessageBubble extends StatelessWidget {
  final Message message;
  final bool isMine;

  /// Адрес файла на сервере (для картинок и вложений).
  final Uri? fileUri;

  /// Заголовки авторизации: файлы отдаются только участникам чата.
  final Map<String, String> headers;

  final VoidCallback? onTapFile;

  const MessageBubble({
    super.key,
    required this.message,
    required this.isMine,
    this.fileUri,
    this.headers = const {},
    this.onTapFile,
  });

  @override
  Widget build(BuildContext context) {
    final background = isMine ? AtlantisColors.bubbleSent : AtlantisColors.bubbleReceived;

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.78,
        ),
        margin: const EdgeInsets.symmetric(vertical: 3, horizontal: 8),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(4),
            topRight: const Radius.circular(4),
            bottomLeft: Radius.circular(isMine ? 4 : 0),
            bottomRight: Radius.circular(isMine ? 0 : 4),
          ),
          border: Border.all(color: AtlantisColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            ..._content(context),
            const SizedBox(height: 4),
            _footer(),
          ],
        ),
      ),
    );
  }

  List<Widget> _content(BuildContext context) {
    if (message.isImage && fileUri != null) {
      return [
        GestureDetector(
          onTap: onTapFile,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: Image.network(
              fileUri.toString(),
              headers: headers,
              fit: BoxFit.cover,
              loadingBuilder: (context, child, progress) {
                if (progress == null) return child;
                return const SizedBox(
                  height: 140,
                  width: 180,
                  child: Center(
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                );
              },
              errorBuilder: (context, error, stack) => const SizedBox(
                height: 100,
                width: 180,
                child: Center(
                  child: Text(
                    'Не удалось загрузить фото',
                    style: TextStyle(color: AtlantisColors.textSecondary, fontSize: 12),
                  ),
                ),
              ),
            ),
          ),
        ),
      ];
    }

    if (message.hasFile) {
      return [
        InkWell(
          onTap: onTapFile,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                message.isVoice ? Icons.mic : Icons.insert_drive_file,
                color: AtlantisColors.accentGold,
                size: 20,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  message.content?.isNotEmpty == true ? message.content! : 'Файл',
                  style: const TextStyle(
                    color: AtlantisColors.textPrimary,
                    fontSize: 14,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
            ],
          ),
        ),
      ];
    }

    return [
      Text(
        message.content ?? '',
        style: const TextStyle(color: AtlantisColors.textPrimary, fontSize: 15),
      ),
    ];
  }

  Widget _footer() {
    final time = DateFormat('HH:mm').format(message.createdAt);

    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Text(
          time,
          style: const TextStyle(color: AtlantisColors.textSecondary, fontSize: 10),
        ),
        if (isMine) ...[
          const SizedBox(width: 4),
          Icon(
            message.failed
                ? Icons.error_outline
                : message.pending
                    ? Icons.schedule
                    : Icons.check,
            size: 12,
            color: message.failed ? AtlantisColors.red : AtlantisColors.textSecondary,
          ),
        ],
      ],
    );
  }
}
