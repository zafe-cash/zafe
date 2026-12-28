import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import 'desk_group.dart';
import 'desktop_frame.dart';
import 'desktop_kit.dart';
import 'desktop_page.dart';

const kLicensesTitle = 'Open-source licenses';

class DeskLicenses extends StatefulWidget {
  const DeskLicenses({super.key});

  @override
  State<DeskLicenses> createState() => _DeskLicensesState();
}

class _DeskLicensesState extends State<DeskLicenses> {
  late final Future<Map<String, List<LicenseEntry>>> _byPackage = _read();
  final _place = ScrollController(keepScrollOffset: false);
  String? _open;
  double _left = 0;

  static Future<Map<String, List<LicenseEntry>>> _read() async {
    final found = <String, List<LicenseEntry>>{};
    await for (final entry in LicenseRegistry.licenses) {
      for (final package in entry.packages) {
        (found[package] ??= []).add(entry);
      }
    }
    final names = found.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return {for (final name in names) name: found[name]!};
  }

  @override
  void dispose() {
    _place.dispose();
    super.dispose();
  }

  void _show(String? package) {
    if (package != null) _left = _place.offset;
    setState(() => _open = package);
    final to = package == null ? _left : 0.0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_place.hasClients) {
        _place.jumpTo(to.clamp(0, _place.position.maxScrollExtent));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final open = _open;
    return PopScope(
      canPop: open == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _show(null);
      },
      child: DeskPushedPage(
        title: open == null
            ? DeskLocation.of(context)?.place?.label ?? 'Settings'
            : 'Licenses',
        onBack: open == null ? null : () => _show(null),
        child: FutureBuilder(
          future: _byPackage,
          builder: (context, read) {
            final all = read.data;
            final rows = all == null
                ? const <Widget>[Center(child: DeskPulse())]
                : open == null
                ? [
                    DeskGroup(
                      rows: [
                        for (final MapEntry(key: name, value: entries)
                            in all.entries)
                          DeskRow(
                            label: name,
                            value: entries.length == 1
                                ? '1 license'
                                : '${entries.length} licenses',
                            onTap: () => _show(name),
                          ),
                      ],
                    ),
                  ]
                : [
                    for (final entry in all[open]!) ...[
                      for (final part in entry.paragraphs)
                        Padding(
                          padding: EdgeInsets.only(
                            top: 10,
                            left: 16.0 * part.indent.clamp(0, 6),
                          ),
                          child: Text(
                            part.text,
                            textAlign:
                                part.indent == LicenseParagraph.centeredIndent
                                ? TextAlign.center
                                : TextAlign.start,
                            style: DesktopType.body.copyWith(
                              color: d.inkSecondary,
                            ),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Container(height: 1, color: d.line),
                      ),
                    ],
                  ];
            return ListView.builder(
              controller: _place,
              padding: const EdgeInsets.fromLTRB(40, 70, 40, 60),
              itemCount: rows.length + 1,
              itemBuilder: (context, i) => Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: SizedBox(
                    width: double.infinity,
                    child: i == 0
                        ? Semantics(
                            header: true,
                            child: Text(
                              open ?? kLicensesTitle,
                              style: DesktopType.pageTitle.copyWith(
                                color: d.ink,
                              ),
                            ),
                          )
                        : rows[i - 1],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
