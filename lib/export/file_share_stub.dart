// SPDX-License-Identifier: GPL-3.0-or-later
import 'file_share.dart';

bool canShareFiles() => false;

Future<ShareOutcome> shareTextFile(
  String name,
  String content,
  String mimeType,
) async => ShareOutcome.unsupported;
