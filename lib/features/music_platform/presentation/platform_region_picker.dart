import '../../../shared/widgets/beta_anchored_menu.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../shared/widgets/liquid_glass_sheet.dart';
import '../domain/platform_regions.dart';
import '../../themes/music_typography.dart';

Future<({String province, String city})?> showPlatformRegionPicker(
  BuildContext context,
  List<MusicRegion> regions, {
  String? province,
  String? city,
}) => showLiquidGlassBottomSheet<({String province, String city})>(
  context: context,
  useRootNavigator: true,
  useSafeArea: true,
  desktopMaxWidth: 348,
  desktopCloseButton: false,
  builder: (_) =>
      _RegionPicker(regions: regions, province: province, city: city),
);

class _RegionPicker extends StatefulWidget {
  const _RegionPicker({required this.regions, this.province, this.city});
  final List<MusicRegion> regions;
  final String? province, city;
  @override
  State<_RegionPicker> createState() => _RegionPickerState();
}

class _RegionPickerState extends State<_RegionPicker> {
  late final List<MusicRegion> _regions;
  late final FixedExtentScrollController _provinces, _cities;
  late int _province, _city;
  @override
  void initState() {
    super.initState();
    _regions = [...widget.regions];
    final selected = resolveMusicRegion(
      _regions,
      province: widget.province,
      city: widget.city,
    );
    _province = _regions.indexOf(
      selected.province ?? const MusicRegion('', '', []),
    );
    if (_province < 0 &&
        widget.province?.trim().isNotEmpty == true &&
        !RegExp(r'^\d+$').hasMatch(widget.province!.trim())) {
      // Preserve an existing overseas/legacy region even when it is outside
      // this offline mainland data set. Merely opening the picker writes none.
      _regions.add(
        MusicRegion(widget.province!, '', [
          (
            name:
                widget.city?.isNotEmpty == true &&
                    !RegExp(r'^\d+$').hasMatch(widget.city!)
                ? widget.city!
                : widget.province!,
            code: '',
          ),
        ]),
      );
      // Keep national order starting with Beijing; a named legacy value stays
      // selected at the end, never as a synthetic first entry.
      _province = _regions.length - 1;
    }
    if (_province < 0) _province = 0;
    _city = _regions[_province].cities.indexWhere(
      (c) => musicRegionMatches(c.name, c.code, widget.city),
    );
    if (_city < 0) _city = 0;
    _provinces = FixedExtentScrollController(initialItem: _province);
    _cities = FixedExtentScrollController(initialItem: _city);
  }

  @override
  void dispose() {
    _provinces.dispose();
    _cities.dispose();
    super.dispose();
  }

  Widget _desktopPicker(BuildContext context) {
    final cities = _regions[_province].cities;
    // Province changes must select a city from the new province before save.
    Widget field({
      required String label,
      required int selected,
      required List<String> options,
      required ValueChanged<int> select,
    }) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 4),
        BetaAnchoredMenu<int>(
          tooltip: label,
          value: selected,
          values: List.generate(options.length, (index) => index),
          label: (index) => options[index],
          onSelected: select,
          minimumWidth: 0,
          matchTriggerWidth: true,
        ),
      ],
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('选择地区', style: MusicTypography.titleEmphasis),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: field(
                  label: '省份',
                  selected: _province,
                  options: [for (final region in _regions) region.name],
                  select: (value) => setState(() {
                    _province = value;
                    _city = 0;
                  }),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: field(
                  label: '城市',
                  selected: _city,
                  options: [for (final city in cities) city.name],
                  select: (value) => setState(() => _city = value),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            children: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, (
                  province: _regions[_province].name,
                  city: cities[_city].name,
                )),
                child: const Text('完成'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => isWindowsDesktop
      ? _desktopPicker(context)
      : SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    CupertinoButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('取消'),
                    ),
                    const Expanded(
                      child: Text(
                        '选择地区',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: MusicTypography.bodySize,
                          fontWeight: MusicTypography.titleWeight,
                        ),
                      ),
                    ),
                    CupertinoButton(
                      onPressed: () => Navigator.pop(context, (
                        province: _regions[_province].name,
                        city: _regions[_province].cities[_city].name,
                      )),
                      child: const Text('完成'),
                    ),
                  ],
                ),
                SizedBox(
                  height: 240,
                  child: Row(
                    children: [
                      Expanded(
                        child: CupertinoPicker(
                          scrollController: _provinces,
                          itemExtent: 42,
                          onSelectedItemChanged: (value) {
                            setState(() {
                              _province = value;
                              _city = 0;
                            });
                            if (_cities.hasClients) _cities.jumpToItem(0);
                          },
                          children: [
                            for (final region in _regions)
                              Center(
                                child: Text(
                                  region.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: MusicTypography.bodySize,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: CupertinoPicker(
                          scrollController: _cities,
                          itemExtent: 42,
                          onSelectedItemChanged: (value) => _city = value.clamp(
                            0,
                            _regions[_province].cities.length - 1,
                          ),
                          children: [
                            for (final city in _regions[_province].cities)
                              Center(
                                child: Text(
                                  city.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: MusicTypography.bodySize,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
}
