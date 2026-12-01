// SPDX-License-Identifier: GPL-3.0-or-later
//
// Gaveta "Este código não é o CNP": o código de barras lido é o EAN do
// fabricante; pede-se o CNP (7 dígitos) impresso na caixa. Só aparece uma
// vez por produto: a ligação fica guardada.

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';

import '../../../app/theme/app_theme.dart';
import '../../../app/ui/motion.dart';
import '../../../export/cnp_links.dart';
import '../../../l10n/localized_text.dart';

/// Devolve o CNP escrito (7 dígitos), ou null se a pessoa desistir. Na
/// contagem ([counting]) desistir é "Não contar": sem CNP não conta.
Future<String?> askCnp(
  BuildContext context, {
  required String name,
  required String productCode,
  String? progress,
  String? foreignCountry,
  bool counting = false,
}) {
  return showAppBottomSheet<String>(
    context: context,
    backgroundColor: Theme.of(context).cardColor,
    isScrollControlled: true,
    builder: (context) => CnpSheet(
      name: name,
      productCode: productCode,
      progress: progress,
      foreignCountry: foreignCountry,
      counting: counting,
    ),
  );
}

class CnpSheet extends StatefulWidget {
  const CnpSheet({
    super.key,
    required this.name,
    required this.productCode,
    this.progress,
    this.foreignCountry,
    this.counting = false,
  });

  /// Pedido na contagem: sem CNP a caixa não conta.
  final bool counting;

  final String name;
  final String productCode;

  /// Ex.: "2 de 3" quando se pedem vários seguidos na exportação.
  final String? progress;

  /// País do código nacional do DataMatrix (ex.: "Espanha"), se for de fora.
  final String? foreignCountry;

  @override
  State<CnpSheet> createState() => _CnpSheetState();
}

class _CnpSheetState extends State<CnpSheet> {
  final _controller = TextEditingController();

  bool get _valid => CnpLinks.isValidCnp(_controller.text);

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => setState(() {}));
  }

  /// Fecha o teclado antes da gaveta, para não ficar o espaço dele.
  void _close([String? cnp]) {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(cnp);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          context.s(20),
          0,
          context.s(20),
          context.s(20) + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.progress != null)
              Text(widget.progress!, style: theme.textTheme.labelMedium),
            Text(
              widget.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium,
            ),
            SizedBox(height: context.s(6)),
            Text('Falta o CNP', style: theme.textTheme.titleLarge),
            SizedBox(height: context.s(6)),
            Text(
              widget.foreignCountry != null
                  ? 'DataMatrix de ${widget.foreignCountry}: sem CNP.'
                  : 'O código de barras não é o CNP.',
              style: theme.textTheme.bodyMedium,
            ),
            SizedBox(height: context.s(4)),
            Text(
              widget.counting
                  ? 'Escreva o CNP da caixa (7 dígitos). Sem CNP não conta.'
                  : 'Escreva o CNP da caixa (7 dígitos).',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            SizedBox(height: context.s(16)),
            TextField(
              key: const Key('cnp-field'),
              controller: _controller,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(7),
              ],
              style: theme.textTheme.headlineSmall?.copyWith(
                letterSpacing: 2,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              decoration: const InputDecoration(
                labelText: 'CNP',
                hintText: '7 dígitos',
              ),
              onSubmitted: (_) {
                if (_valid) _close(_controller.text);
              },
            ),
            SizedBox(height: context.s(16)),
            Pressable(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 56)),
                onPressed: _valid ? () => _close(_controller.text) : null,
                icon: const Icon(Icons.check_rounded),
                label: const Text('Guardar CNP', maxLines: 1),
              ),
            ),
            SizedBox(height: context.s(6)),
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
              onPressed: _close,
              child: Text(
                widget.counting ? 'Não contar' : 'Cancelar',
                maxLines: 1,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
