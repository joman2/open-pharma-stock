// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:flutter/material.dart' hide Text;

import '../../../app/theme/app_theme.dart';
import '../../../export/file_profile.dart';
import '../../../export/inventory_exporter.dart';
import '../../../l10n/localized_text.dart';

class FileProfileEditResult {
  const FileProfileEditResult(this.profile, {this.deleted = false});

  final FileProfile profile;
  final bool deleted;
}

/// Folha para criar/editar um perfil de ficheiro de largura fixa.
/// Os dígitos usam botões −/+ (sem teclado), para não tapar o ecrã.
class FileProfileEditor extends StatefulWidget {
  const FileProfileEditor({
    super.key,
    required this.profile,
    this.canDelete = false,
  });

  final FileProfile profile;
  final bool canDelete;

  @override
  State<FileProfileEditor> createState() => _FileProfileEditorState();
}

class _FileProfileEditorState extends State<FileProfileEditor> {
  late final TextEditingController _name;
  late bool _codeFirst;
  late int _codeDigits;
  late int _quantityDigits;
  late String _separator;
  late String _extension;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.profile.name);
    _codeFirst = widget.profile.codeFirst;
    _codeDigits = widget.profile.codeDigits;
    _quantityDigits = widget.profile.quantityDigits;
    _separator = widget.profile.separator;
    _extension = widget.profile.extension;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  FileProfile get _current => widget.profile.copyWith(
    name: _name.text.trim().isEmpty ? 'Perfil' : _name.text.trim(),
    codeFirst: _codeFirst,
    codeDigits: _codeDigits,
    quantityDigits: _quantityDigits,
    separator: _separator,
    extension: _extension,
  );

  @override
  Widget build(BuildContext context) {
    final example = InventoryExporter.formatFixedWidth([
      (code: '5601234567890', quantity: 2),
    ], _current).trimRight();
    final mono = Theme.of(context).textTheme.bodyLarge?.copyWith(
      fontFamily: 'monospace',
      color: context.palette.success,
    );
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 0,
        bottom: 16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Perfil do ficheiro',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: 'Fechar',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _name,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => FocusScope.of(context).unfocus(),
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Nome do perfil'),
            ),
            const SizedBox(height: 20),
            DigitsStepper(
              label: 'Dígitos do código',
              value: _codeDigits,
              max: FileProfile.maxCodeDigits,
              onChanged: (v) => setState(() => _codeDigits = v),
            ),
            const SizedBox(height: 12),
            DigitsStepper(
              label: 'Dígitos da quantidade',
              value: _quantityDigits,
              max: FileProfile.maxQuantityDigits,
              onChanged: (v) => setState(() => _quantityDigits = v),
            ),
            const SizedBox(height: 20),
            Text(
              'ORDEM DOS CAMPOS',
              style: Theme.of(context).textTheme.labelMedium,
            ),
            const SizedBox(height: 8),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('Código, Quantidade')),
                ButtonSegment(value: false, label: Text('Quantidade, Código')),
              ],
              selected: {_codeFirst},
              onSelectionChanged: (v) => setState(() => _codeFirst = v.first),
            ),
            const SizedBox(height: 20),
            Text('SEPARADOR', style: Theme.of(context).textTheme.labelMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final entry in FileProfile.separators.entries)
                  ChoiceChip(
                    label: Text(entry.value),
                    selected: _separator == entry.key,
                    onSelected: (_) => setState(() => _separator = entry.key),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            Text('EXTENSÃO', style: Theme.of(context).textTheme.labelMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final ext in FileProfile.extensions)
                  ChoiceChip(
                    label: Text('.$ext'),
                    selected: _extension == ext,
                    onSelected: (_) => setState(() => _extension = ext),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            Text(
              'EXEMPLO (2 embalagens de 5601234567890)',
              style: Theme.of(context).textTheme.labelMedium,
            ),
            const SizedBox(height: 6),
            SelectableText(example.isEmpty ? '—' : example, style: mono),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: () =>
                  Navigator.of(context).pop(FileProfileEditResult(_current)),
              child: const Text('Guardar perfil'),
            ),
            if (widget.canDelete) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => Navigator.of(
                  context,
                ).pop(FileProfileEditResult(widget.profile, deleted: true)),
                child: const Text('Apagar perfil'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Linha com rótulo e botões −/+ para dígitos (sem teclado).
class DigitsStepper extends StatelessWidget {
  const DigitsStepper({
    super.key,
    required this.label,
    required this.value,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final int value;
  final int max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: Text(label)),
        IconButton.outlined(
          tooltip: 'Menos',
          onPressed: value > FileProfile.minDigits
              ? () => onChanged(value - 1)
              : null,
          icon: const Icon(Icons.remove),
        ),
        SizedBox(
          width: 44,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        IconButton.outlined(
          tooltip: 'Mais',
          onPressed: value < max ? () => onChanged(value + 1) : null,
          icon: const Icon(Icons.add),
        ),
      ],
    );
  }
}
