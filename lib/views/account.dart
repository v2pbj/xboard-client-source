import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/panel_account.dart';
import 'package:fl_clash/providers/panel_update.dart';
import 'package:fl_clash/providers/client_notice.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

class AccountView extends ConsumerStatefulWidget {
  const AccountView({super.key});

  @override
  ConsumerState<AccountView> createState() => _AccountViewState();
}

class _AccountViewState extends ConsumerState<AccountView> {
  late final TextEditingController _baseUrlController;
  late final TextEditingController _emailController;
  late final TextEditingController _passwordController;
  bool _syncingBaseUrl = false;

  @override
  void initState() {
    super.initState();
    final account = ref.read(panelAccountProvider);
    _baseUrlController = TextEditingController(text: account.baseUrl);
    _emailController = TextEditingController(text: account.email);
    _passwordController = TextEditingController();
    unawaited(_syncBaseUrl());
    unawaited(_loadNotice(account.baseUrl));
  }

  Future<void> _syncBaseUrl() async {
    if (_syncingBaseUrl) return;
    _syncingBaseUrl = true;
    try {
      final candidate = await ref
          .read(panelAccountProvider.notifier)
          .syncBaseUrl();
      if (!mounted || candidate == null) return;
      final notifier = ref.read(panelAccountProvider.notifier);
      if (!notifier.beginMigrationPrompt()) return;
      try {
        final zh = Localizations.localeOf(context).languageCode == 'zh';
        final confirmed = await dialogs.showMessage(
          title: context.appLocalizations.tip,
          message: TextSpan(
            text: zh
                ? '面板地址已更新：\n$candidate\n\n是否切换到新地址？'
                : 'The panel address changed to:\n$candidate\n\nSwitch to it?',
          ),
        );
        if (confirmed != true || !mounted) return;
        await notifier.switchBaseUrl(candidate);
        if (!mounted) return;
        _baseUrlController.text = candidate;
        await _loadNotice(candidate);
      } finally {
        notifier.endMigrationPrompt();
      }
    } on Exception catch (error) {
      if (!mounted) return;
      context.showNotifier('$error', level: MessageLevel.error);
    } finally {
      _syncingBaseUrl = false;
    }
  }

  Future<void> _loadNotice(String baseUrl) async {
    await ref.read(clientNoticeProvider.notifier).refresh(baseUrl);
  }

  @override
  void dispose() {
    _baseUrlController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action, String tip) async {
    try {
      await action();
      if (!mounted) return;
      context.showNotifier(tip, level: MessageLevel.success);
    } on Exception catch (error) {
      if (!mounted) return;
      context.showNotifier('$error', level: MessageLevel.error);
    }
  }

  Future<void> _login() {
    return _run(() async {
      final accountAction = ref.read(panelAccountProvider.notifier);
      await accountAction.login(
        baseUrl: _baseUrlController.text,
        email: _emailController.text,
        password: _passwordController.text,
      );
      await _syncBaseUrl();
      try {
        await _loadNotice(ref.read(panelAccountProvider).baseUrl);
      } on Exception catch (error) {
        if (mounted) {
          context.showNotifier('$error', level: MessageLevel.warning);
        }
      }
      await accountAction.importProfile(label: _emailController.text.trim());
    }, context.appLocalizations.accountLoginSuccess);
  }

  Future<void> _updateSubscription() {
    return _run(() async {
      final accountAction = ref.read(panelAccountProvider.notifier);
      await accountAction.refresh();
      try {
        await _loadNotice(ref.read(panelAccountProvider).baseUrl);
      } on Exception catch (error) {
        if (mounted) {
          context.showNotifier('$error', level: MessageLevel.warning);
        }
      }
      await accountAction.importProfile();
    }, context.appLocalizations.accountSubscriptionUpdated);
  }

  Future<void> _openRenew() async {
    final renewUrl = ref.read(panelAccountProvider).renewUrl;
    if (renewUrl.isEmpty) return;
    await launchUrl(Uri.parse(renewUrl), mode: LaunchMode.externalApplication);
  }

  String _renewLabel() => Localizations.localeOf(context).languageCode == 'zh'
      ? '立即续费'
      : 'Renew now';

  Future<void> _logout() {
    return _run(
      () => ref.read(panelAccountProvider.notifier).logout(),
      context.appLocalizations.accountLoggedOut,
    );
  }

  Widget _noticeCard(ClientNotice notice) {
    return CommonCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text(notice.title, style: AppTextStyle.title3.of(context)),
          if (notice.body.isNotEmpty) Text(notice.body),
          if (notice.linkUrl.isNotEmpty)
            TextButton(
              onPressed: () => launchUrl(
                Uri.parse(notice.linkUrl),
                mode: LaunchMode.externalApplication,
              ),
              child: Text(notice.linkLabel),
            ),
        ],
      ),
    );
  }

  List<Widget> _buildLoginForm() {
    final appLocalizations = context.appLocalizations;
    return [
      const SizedBox(height: 8),
      TextField(
        controller: _baseUrlController,
        autocorrect: false,
        keyboardType: TextInputType.url,
        decoration: InputDecoration(
          labelText: appLocalizations.panelBaseUrl,
          hintText: 'https://your-panel.example.com',
        ),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _emailController,
        autocorrect: false,
        keyboardType: TextInputType.emailAddress,
        decoration: InputDecoration(labelText: appLocalizations.email),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _passwordController,
        obscureText: true,
        decoration: InputDecoration(labelText: appLocalizations.password),
      ),
      const SizedBox(height: 20),
      FilledButton(
        onPressed: _login,
        child: Text(appLocalizations.accountLoginAndImport),
      ),
      const SizedBox(height: 8),
      Text(appLocalizations.accountLoginFormDesc, textAlign: TextAlign.center),
    ];
  }

  String get _homeUrl {
    final noticeHome = ref.watch(clientNoticeProvider).homeUrl;
    return noticeHome.isNotEmpty
        ? noticeHome
        : ref.watch(panelUpdateProvider).homeUrl;
  }

  List<Widget> _buildAccount(PanelAccountState account) {
    final appLocalizations = context.appLocalizations;
    return [
      const SizedBox(height: 8),
      generateSection(
        title: appLocalizations.myAccount,
        items: [
          ListItem(
            title: Text(appLocalizations.email),
            subtitle: Text(account.email),
          ),
          ListItem(
            title: Text(appLocalizations.plan),
            subtitle: Text(account.planName.isEmpty ? '—' : account.planName),
          ),
          ListItem(
            title: Text(appLocalizations.panelBaseUrl),
            subtitle: Text(account.baseUrl),
          ),
          if (_homeUrl.isNotEmpty)
            ListItem(
              title: Text(appLocalizations.permanentHome),
              subtitle: Text(_homeUrl),
              onTap: () => launchUrl(
                Uri.parse(_homeUrl),
                mode: LaunchMode.externalApplication,
              ),
            ),
          ListItem(
            title: Text(appLocalizations.expireTime),
            subtitle: Text(_formatTime(account.expiredAt)),
          ),
          ListItem(
            title: Text(appLocalizations.usedOfTotal),
            subtitle: Text(
              '${_formatBytes(account.used)} / '
              '${account.transferEnable <= 0 ? appLocalizations.unlimited : _formatBytes(account.transferEnable)}',
            ),
          ),
        ],
      ),
      const SizedBox(height: 16),
      FilledButton(onPressed: _openRenew, child: Text(_renewLabel())),
      const SizedBox(height: 8),
      OutlinedButton(
        onPressed: _updateSubscription,
        child: Text(appLocalizations.updateSubscription),
      ),
      const SizedBox(height: 8),
      OutlinedButton(onPressed: _logout, child: Text(appLocalizations.logout)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(panelAccountProvider);
    final notice = ref.watch(clientNoticeProvider);
    ref.listen(panelAccountProvider.select((state) => state.baseUrl), (
      previous,
      next,
    ) {
      if (next.isNotEmpty && _baseUrlController.text.trim().isEmpty) {
        _baseUrlController.text = next;
      }
      if (next.isNotEmpty && next != previous) {
        unawaited(_loadNotice(next));
      }
    });
    return CommonScaffold(
      isLoading: account.isLoading,
      title: context.appLocalizations.account,
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16).copyWith(
          top: context.contentTopPadding,
          bottom: 32 + context.bottomInset,
        ),
        children: [
          if (notice.visible) ...[
            _noticeCard(notice),
            const SizedBox(height: 16),
          ],
          ...account.isLoggedIn ? _buildAccount(account) : _buildLoginForm(),
        ],
      ),
    );
  }
}

/// Opens the panel account page; the page itself reads the account state.
void openAccountView(BuildContext context) {
  showExtend(
    context,
    props: const ExtendProps(forceFull: true),
    builder: (_) => const AccountView(),
  );
}

/// The panel sign-in an empty profile list offers, at [size].
class AccountLoginButton extends StatelessWidget {
  const AccountLoginButton({super.key, this.size = TonalButtonSize.bar});

  final TonalButtonSize size;

  @override
  Widget build(BuildContext context) {
    return TonalButton(
      size: size,
      glyph: AppGlyphs.cloudSync,
      label: context.appLocalizations.accountLogin,
      onPressed: () => openAccountView(context),
    );
  }
}

String _formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var index = 0;
  while (value >= 1024 && index < units.length - 1) {
    value /= 1024;
    index++;
  }
  final digits = value >= 100 || index == 0 ? 0 : 2;
  return '${value.toStringAsFixed(digits)} ${units[index]}';
}

String _formatTime(int seconds) {
  if (seconds <= 0) return '—';
  final time = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  final month = time.month.toString().padLeft(2, '0');
  final day = time.day.toString().padLeft(2, '0');
  return '${time.year}-$month-$day';
}
