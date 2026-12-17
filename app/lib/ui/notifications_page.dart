import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import '../core/community.dart';
import '../data/app_store.dart';
import 'chrome.dart';
import 'community_widgets.dart';
import 'layout.dart';

class NotificationBell extends StatelessWidget {
  const NotificationBell({required this.store, required this.onTap, super.key});
  final AppStore store;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final button = GlassIconButton(
      key: const ValueKey('notifications-button'),
      semanticLabel: store.t('notifications'),
      icon: const Icon(CupertinoIcons.bell),
      onPressed: onTap,
    );
    if (store.unreadNotifications <= 0) return button;
    return GlassBadge(
      count: store.unreadNotifications,
      backgroundColor: CupertinoColors.systemRed,
      child: button,
    );
  }
}

class NotificationsPage extends StatefulWidget {
  const NotificationsPage({required this.store, super.key});
  final AppStore store;
  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage>
    with WidgetsBindingObserver {
  final _title = GlassLargeTitleController();
  AppStore get store => widget.store;
  bool _unreadOnly = false;
  String? _openingId;
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(store.refreshNotifications(force: false));
    _refresh = Timer.periodic(AppStore.notificationRefreshInterval, (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          ModalRoute.of(context)?.isCurrent == true) {
        unawaited(store.refreshNotifications());
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        mounted &&
        ModalRoute.of(context)?.isCurrent == true) {
      unawaited(store.refreshNotifications(force: false));
    }
  }

  Future<void> _openItem(AnimeNotification item) async {
    if (_openingId != null) return;
    setState(() => _openingId = item.id);
    try {
      await store.openNotification(item);
      if (mounted && store.browserVisible) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _openingId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final layout = AppLayout.of(context);
    final hPad = layout.pageHorizontalPadding(maxWidth: 780);
    final safe = MediaQuery.paddingOf(context);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final filtered =
            _unreadOnly &&
            store.unreadNotifications < store.notifications.length;
        final items = filtered
            ? store.notifications
                  .where((item) => !store.notificationRead(item))
                  .toList()
            : store.notifications;
        return GlassScaffold(
          key: const ValueKey('notifications-page'),
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
          statusBarStyle: GlassStatusBarStyle.auto,
          appBar: GlassAppBar(
            title: Text(store.t('notifications')),
            largeTitleController: _title,
            padding: layout.appBarPadding(hPad),
            leading: glassBackButton(context, store),
            actions: [
              GlassButtonGroup.icons(
                key: const ValueKey('notifications-actions-capsule'),
                iconSize: 20,
                itemPadding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 9,
                ),
                items: [
                  GlassButtonGroupItem(
                    icon: const Icon(CupertinoIcons.checkmark_alt_circle),
                    label: store.t('markAllRead'),
                    enabled: store.unreadNotifications > 0,
                    onTap: store.markNotificationsRead,
                  ),
                  GlassButtonGroupItem(
                    icon: const Icon(CupertinoIcons.arrow_clockwise),
                    label: store.t('refresh'),
                    enabled: !store.notificationsLoading,
                    onTap: store.refreshNotifications,
                  ),
                ],
              ),
            ],
          ),
          body: CustomScrollView(
            controller: _title.scrollController,
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              BahaSliverRefreshControl(
                topInset: safe.top + 44,
                onRefresh: store.refreshNotifications,
              ),
              GlassLargeTitle(
                text: store.t('notifications'),
                controller: _title,
                padding: EdgeInsets.fromLTRB(hPad.left, 4, hPad.right, 14),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(hPad.left, 0, hPad.right, 10),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: BahaSegmentedControl(
                        key: const ValueKey('notifications-filter-control'),
                        minHeight: 42,
                        fontSize: 14,
                        insetIndicator: true,
                        selectedIndex: _unreadOnly ? 1 : 0,
                        segments: [
                          GlassSegment(label: store.t('all')),
                          GlassSegment(
                            label:
                                '${store.t('unread')} ${store.unreadNotifications}',
                          ),
                        ],
                        onSegmentSelected: (index) =>
                            setState(() => _unreadOnly = index == 1),
                      ),
                    ),
                  ),
                ),
              ),
              if (store.notificationsLoading && !store.hasNotificationSnapshot)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: CupertinoActivityIndicator()),
                )
              else ...[
                if (store.notificationsError != null || items.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: hPad,
                      child: _status(context, hasItems: items.isNotEmpty),
                    ),
                  ),
                // Keep the visible covers in the full list mounted while
                // filtering. Both lists still build their rows lazily.
                SliverVisibility(
                  key: const ValueKey('notifications-all-list'),
                  visible: !filtered,
                  maintainState: true,
                  sliver: _notificationList(store.notifications, hPad),
                ),
                if (filtered) _notificationList(items, hPad),
                SliverToBoxAdapter(child: SizedBox(height: safe.bottom + 24)),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _status(BuildContext context, {required bool hasItems}) {
    final error = store.notificationsError;
    if (error == null) {
      return CommunityEmpty(
        icon: CupertinoIcons.bell,
        title: store.t(
          _unreadOnly ? 'noUnreadNotifications' : 'noNotifications',
        ),
        message: store.t('noNotificationsHint'),
      );
    }
    if (hasItems) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(
          communityError(store, error),
          style: TextStyle(fontSize: 13, color: secondary(context)),
        ),
      );
    }
    final login = error == 'login';
    return CommunityEmpty(
      icon: login
          ? CupertinoIcons.person_crop_circle
          : CupertinoIcons.wifi_exclamationmark,
      title: communityError(store, error),
      action: GlassActionPill(
        label: store.t(login ? 'connectAccount' : 'retry'),
        onTap: login
            ? () {
                Navigator.pop(context);
                store.connectAccount();
              }
            : store.refreshNotifications,
      ),
    );
  }

  Widget _notificationList(List<AnimeNotification> items, EdgeInsets padding) {
    final indices = {
      for (final (index, item) in items.indexed)
        ValueKey('notification-item-${item.id}'): index,
    };
    return SliverPadding(
      padding: padding,
      sliver: SliverList.builder(
        itemCount: items.length,
        findChildIndexCallback: (key) => indices[key],
        itemBuilder: (context, index) =>
            _notificationRow(context, items[index]),
      ),
    );
  }

  Widget _notificationRow(BuildContext context, AnimeNotification item) {
    final read = store.notificationRead(item);
    final opening = _openingId == item.id;
    final cover = ClipRSuperellipse(
      borderRadius: BorderRadius.circular(BahaRadius.tile),
      child: Artwork(item.cover, width: 60, height: 60),
    );
    return Row(
      key: ValueKey('notification-item-${item.id}'),
      children: [
        Expanded(
          child: Semantics(
            button: true,
            child: PressableSurface(
              key: ValueKey('notification-${item.videoId}'),
              pressedScale: 0.985,
              onTap: _openingId == null
                  ? () => unawaited(_openItem(item))
                  : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Row(
                  children: [
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        cover,
                        if (!read)
                          Positioned.fill(
                            child: GlassBadge.dot(
                              dotColor: brandBlue,
                              semanticLabel: store.t('unread'),
                              position: BadgePosition.topLeft,
                              child: const SizedBox.expand(),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.title,
                            style: TextStyle(
                              fontSize: 14,
                              height: 1.5,
                              fontWeight: read
                                  ? FontWeight.w400
                                  : FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            item.time,
                            style: TextStyle(
                              color: secondary(context),
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (read && !opening) ...[
                      const SizedBox(width: 10),
                      Icon(
                        CupertinoIcons.chevron_right,
                        size: 14,
                        color: secondary(context),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        if (opening)
          const SizedBox.square(
            dimension: 44,
            child: Center(child: CupertinoActivityIndicator(radius: 8)),
          )
        else if (!read)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 10),
            child: GlassIconButton(
              key: ValueKey('notification-mark-read-${item.id}'),
              semanticLabel: store.t('markRead'),
              size: 44,
              icon: const Icon(
                CupertinoIcons.checkmark,
                color: brandBlue,
                size: 20,
              ),
              onPressed: () => store.markNotificationsRead(item),
            ),
          ),
      ],
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refresh?.cancel();
    _title.dispose();
    super.dispose();
  }
}
