import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../data/app_store.dart';
import '../data/dlna_renderer.dart';
import 'glass_alert.dart';
import 'glass_settings_menu.dart';

class DlnaMenu extends StatefulWidget {
  const DlnaMenu({
    required this.store,
    required this.triggerBuilder,
    required this.onOpen,
    required this.onClose,
    required this.casting,
    this.controller,
    super.key,
  });

  final AppStore store;
  final Widget Function(BuildContext, VoidCallback) triggerBuilder;
  final VoidCallback onOpen, onClose;
  final bool casting;
  final GlassSettingsMenuController? controller;

  @override
  State<DlnaMenu> createState() => _DlnaMenuState();
}

class _DlnaMenuState extends State<DlnaMenu> {
  final _ownedMenu = GlassSettingsMenuController();
  GlassSettingsMenuController get _menu => widget.controller ?? _ownedMenu;
  int _search = 0;
  List<DlnaRenderer>? _devices;
  AppStore get store => widget.store;

  Future<List<DlnaRenderer>> _find({String? address}) async {
    try {
      return await store.nativeHttpPlayback?.findTelevisions(
            address: address,
          ) ??
          const [];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _open() async {
    widget.onOpen();
    if (widget.casting) return;
    final search = ++_search;
    setState(() => _devices = null);
    final devices = await _find();
    if (mounted && search == _search) setState(() => _devices = devices);
  }

  void _reopen() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _menu.open();
    });
  }

  Future<void> _manual() async {
    final store = widget.store;
    final session = store.nativeHttpPlayback;
    var address = '';
    var searching = false;
    var message = 'castNetworkHint';
    widget.onOpen();
    final DlnaRenderer? device;
    try {
      device = await showGlassAlertRoute<DlnaRenderer>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, update) {
            Future<void> connect() async {
              if (searching ||
                  !mounted ||
                  store.nativeHttpPlayback != session) {
                return;
              }
              if (!isDlnaAddress(address)) {
                update(() => message = 'castInvalidIp');
                return;
              }
              FocusScope.of(context).unfocus();
              update(() => searching = true);
              final devices = await _find(address: address);
              if (!context.mounted ||
                  ModalRoute.of(context)?.isCurrent != true) {
                return;
              }
              if (devices.isNotEmpty) {
                Navigator.pop(context, devices.first);
              } else {
                update(() {
                  searching = false;
                  message = 'castNotFound';
                });
              }
            }

            return Padding(
              padding: MediaQuery.viewInsetsOf(context),
              child: GlassAlert(
                title: store.t('castManual'),
                compactWidth: true,
                message: store.t(searching ? 'castSearching' : message),
                content: GlassTextField(
                  key: const ValueKey('dlna-ip'),
                  surfaceStyle: GlassSurfaceStyle.solid,
                  shape: const LiquidRoundedSuperellipse(borderRadius: 14),
                  placeholder: '192.168.1.100',
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.search,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                    LengthLimitingTextInputFormatter(15),
                  ],
                  enabled: !searching,
                  onChanged: (value) => address = value,
                  onSubmitted: (_) => connect(),
                ),
                actions: [
                  GlassAlertAction(
                    label: store.t('cancel'),
                    onPressed: () => Navigator.pop(context),
                  ),
                  if (!searching)
                    GlassAlertAction(
                      label: store.t('search'),
                      isPrimary: true,
                      onPressed: connect,
                    ),
                ],
              ),
            );
          },
        ),
      );
    } finally {
      widget.onClose();
    }
    if (mounted && device != null && store.nativeHttpPlayback == session) {
      await session?.castTo(device);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = store.nativeHttpPlayback;
    final devices = _devices;
    final dark = store.playerFullscreen;
    return GlassSettingsMenu(
      controller: _menu,
      platformViewBackdrop: true,
      forceDark: dark,
      onOpen: _open,
      onClose: () {
        _search++;
        widget.onClose();
      },
      triggerBuilder: widget.triggerBuilder,
      items: [
        if (widget.casting)
          glassSettingsActionItem(
            context,
            key: const ValueKey('dlna-stop'),
            title: store.t('castStop'),
            icon: CupertinoIcons.stop_circle,
            forceDark: dark,
            onTap: () => session?.stopCasting(),
          )
        else ...[
          if (devices != null)
            for (final device in devices)
              glassSettingsActionItem(
                context,
                title: device.name,
                icon: CupertinoIcons.tv,
                forceDark: dark,
                onTap: () => session?.castTo(device),
              ),
          glassSettingsActionItem(
            context,
            key: const ValueKey('dlna-search'),
            title: store.t(
              devices == null
                  ? 'castSearching'
                  : devices.isEmpty
                  ? 'castRetry'
                  : 'refresh',
            ),
            icon: devices == null
                ? CupertinoIcons.antenna_radiowaves_left_right
                : CupertinoIcons.arrow_clockwise,
            enabled: devices != null,
            forceDark: dark,
            onTap: devices == null ? _noop : _reopen,
          ),
          glassSettingsActionItem(
            context,
            key: const ValueKey('dlna-manual'),
            title: store.t('castManual'),
            icon: CupertinoIcons.keyboard,
            forceDark: dark,
            onTap: _manual,
          ),
        ],
      ],
    );
  }
}

void _noop() {}
