import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/follow.dart';
import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import '../../services/follow_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_tokens.dart';
import '../../utils/error_text.dart';
import '../../widgets/app_avatar.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/follow_widgets.dart';
import '../../widgets/search_bar.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';
import '../../widgets/state_view.dart';
import '../product/seller_shop_screen.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// The people following an account, or the people it follows.
///
/// One page (20) at a time from the backend, newest follow first, with
/// pull-to-refresh, load-more at the end of the list and a search box that
/// filters on the server. Every Follow button is reconciled against the
/// server's answer, never kept as local-only state.
class FollowListScreen extends StatefulWidget {
  final int userId;
  final FollowListKind kind;

  /// Whose list this is, shown under the title. Optional.
  final String ownerName;

  /// Test seam; the app uses the shared [followService].
  final FollowService? service;

  const FollowListScreen({
    super.key,
    required this.userId,
    required this.kind,
    this.ownerName = '',
    this.service,
  });

  @override
  State<FollowListScreen> createState() => _FollowListScreenState();
}

class _FollowListScreenState extends State<FollowListScreen> {
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();
  Timer? _searchDebounce;

  List<FollowAccount> _accounts = [];
  int? _nextPage;
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  bool _loadMoreFailed = false;

  /// Rows whose follow request is in flight.
  final Set<int> _busy = {};

  /// Bumped on every fresh load so a slow answer for an old search never
  /// replaces the newer one.
  int _generation = 0;

  FollowService get _service => widget.service ?? followService;

  bool get _isOwnList => authProvider.userId == widget.userId;

  String get _search => _searchController.text.trim();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = _accounts.isEmpty;
      _error = null;
      _loadMoreFailed = false;
    });

    try {
      final page = await _service.list(widget.userId, widget.kind, search: _search);
      if (!mounted || generation != _generation) return;
      setState(() {
        _accounts = page.items.toList();
        _nextPage = page.nextPage;
        _loading = false;
      });
      _fillViewport();
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    final page = _nextPage;
    if (page == null || _loadingMore || _loading) return;
    final generation = _generation;
    setState(() {
      _loadingMore = true;
      _loadMoreFailed = false;
    });

    try {
      final result = await _service.list(widget.userId, widget.kind, page: page, search: _search);
      if (!mounted || generation != _generation) return;
      final known = _accounts.map((a) => a.id).toSet();
      setState(() {
        // A follow that happened between pages can shift rows; never show one twice.
        _accounts = [..._accounts, ...result.items.where((a) => !known.contains(a.id))];
        _nextPage = result.nextPage;
        _loadingMore = false;
      });
      _fillViewport();
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loadingMore = false;
        _loadMoreFailed = true;
      });
    }
  }

  /// A first page shorter than the screen never scrolls, so ask for the next
  /// one straight away instead of waiting for a scroll that cannot happen.
  void _fillViewport() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onScroll();
    });
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 300 && !_loadMoreFailed) {
      _loadMore();
    }
  }

  void _onSearchChanged(String _) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      setState(() => _accounts = []);
      _load();
    });
  }

  Future<void> _toggleFollow(FollowAccount account) async {
    if (_busy.contains(account.id)) return;
    final willFollow = !account.isFollowing;
    if (!willFollow && !await confirmUnfollow(context, account.name)) return;
    if (!mounted) return;

    _replace(account.id, (a) => a.copyWith(isFollowing: willFollow));
    setState(() => _busy.add(account.id));

    try {
      final state = willFollow
          ? await _service.follow(account.id)
          : await _service.unfollow(account.id);
      if (!mounted) return;
      _replace(account.id, (a) => a.copyWith(isFollowing: state.isFollowing));
    } catch (e) {
      if (!mounted) return;
      _replace(account.id, (a) => a.copyWith(isFollowing: !willFollow));
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(followErrorMessage(e, following: willFollow)),
          backgroundColor: AppColors.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _busy.remove(account.id));
    }
  }

  void _replace(int id, FollowAccount Function(FollowAccount) update) {
    setState(() {
      _accounts = [
        for (final a in _accounts) a.id == id ? update(a) : a,
      ];
    });
  }

  /// Rows with a public shop open the existing shop page; other accounts have
  /// no public profile page in BagsakAni, so their rows do not navigate.
  void _open(FollowAccount account) {
    final sellerId = account.sellerId;
    if (sellerId == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SellerShopScreen(
          sellerId: sellerId,
          sellerName: account.name,
          sellerImage: account.profileImage,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 750),
            child: Column(
              children: [
                _buildHeader(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.sm),
                  child: AppSearchBar(
                    controller: _searchController,
                    onChanged: _onSearchChanged,
                    hintText: widget.kind == FollowListKind.followers
                        ? l10n.searchFollowers
                        : l10n.searchFollowing,
                  ),
                ),
                Expanded(
                  child: RefreshIndicator(
                    color: AppColors.primaryGreen,
                    onRefresh: _load,
                    child: _buildBody(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      color: AppColors.surface,
      padding: const EdgeInsets.fromLTRB(AppSpace.xs, AppSpace.sm, AppSpace.lg, AppSpace.sm),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.pop(context),
            tooltip: l10n.back,
            icon: Icon(Icons.arrow_back_rounded, color: AppColors.primaryGreen, size: 26),
          ),
          const SizedBox(width: AppSpace.xxs),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.kind.title,
                  style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                ),
                if (widget.ownerName.isNotEmpty)
                  Text(
                    widget.ownerName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// A state panel that still scrolls, so pull-to-refresh works on it.
  Widget _scrollableState(Widget child) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Center(child: child),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return SkeletonList(
        padding: const EdgeInsets.only(top: AppSpace.sm),
        itemCount: 6,
        semanticLabel: l10n.loading2(widget.kind.title.toLowerCase()),
        itemBuilder: (_, _) => const SkeletonMessageTile(),
      );
    }

    final error = _error;
    if (error != null && _accounts.isEmpty) {
      if (error is NetworkException) {
        return _scrollableState(StateView.offline(onAction: _load));
      }
      final notFound = error is ApiException && error.statusCode == 404;
      return _scrollableState(StateView.error(
        title: notFound
            ? l10n.thisAccountIsNoLongerAvailable2
            : l10n.couldNotLoad(widget.kind.title.toLowerCase()),
        message: notFound
            ? null
            : error is UnauthorizedException
                ? l10n.pleaseSignInAgain
                : friendlyError(error, l10n.pleaseTryAgain),
        onAction: notFound ? null : _load,
      ));
    }

    if (_accounts.isEmpty) {
      return _scrollableState(_buildEmpty());
    }

    final showFooter = _nextPage != null || _loadingMore || _loadMoreFailed;
    return ListView.separated(
      controller: _scrollController,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(top: AppSpace.xs, bottom: AppSpace.xl),
      itemCount: _accounts.length + (showFooter ? 1 : 0),
      separatorBuilder: (_, _) => Divider(
        height: 1,
        indent: AppSpace.lg + 56 + AppSpace.md,
        color: AppColors.border,
      ),
      itemBuilder: (context, index) {
        if (index >= _accounts.length) return _buildFooter();
        final account = _accounts[index];
        return _FollowAccountRow(
          account: account,
          busy: _busy.contains(account.id),
          onTap: account.hasShop ? () => _open(account) : null,
          onFollowTap: () => _toggleFollow(account),
        );
      },
    );
  }

  Widget _buildEmpty() {
    if (_search.isNotEmpty) {
      return StateView.empty(
        title: l10n.noMatches,
        message: l10n.nobodyHereMatches(_search),
        icon: Icons.search_off_rounded,
      );
    }
    if (widget.kind == FollowListKind.followers) {
      return StateView.empty(
        title: l10n.noFollowersYet,
        message: l10n.whenPeopleFollowThisAccountThey,
        icon: Icons.people_outline_rounded,
      );
    }
    return StateView.empty(
      title: l10n.notFollowingAnyoneYet,
      message: _isOwnList
          ? l10n.peopleYouFollowWillAppearHere
          : l10n.accountsTheyFollowWillAppearHere,
      icon: Icons.person_add_alt_outlined,
    );
  }

  Widget _buildFooter() {
    if (_loadMoreFailed) {
      return Padding(
        padding: const EdgeInsets.all(AppSpace.lg),
        child: Center(
          child: OutlinedButton.icon(
            onPressed: _loadMore,
            icon: const Icon(Icons.refresh_rounded),
            label: Text(l10n.couldNotLoadMoreTryAgain),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(AppSpace.lg),
      child: Center(
        child: SizedBox(
          width: 28,
          height: 28,
          child: CircularProgressIndicator(strokeWidth: 3, color: AppColors.primaryGreen),
        ),
      ),
    );
  }
}

class _FollowAccountRow extends StatelessWidget {
  final FollowAccount account;
  final bool busy;
  final VoidCallback? onTap;
  final VoidCallback onFollowTap;

  const _FollowAccountRow({
    required this.account,
    required this.busy,
    required this.onTap,
    required this.onFollowTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.md),
        child: Row(
          children: [
            UserAvatar(imageUrl: account.profileImage, radius: 28),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          account.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppTextSize.bodyLarge,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primaryText,
                          ),
                        ),
                      ),
                      if (account.isVerifiedSeller) ...[
                        const SizedBox(width: AppSpace.xs),
                        Icon(
                          Icons.verified_rounded,
                          size: 18,
                          color: AppColors.brightAccent,
                          semanticLabel: l10n.verified,
                        ),
                      ],
                    ],
                  ),
                  if (account.hasShop) ...[
                    const SizedBox(height: AppSpace.xxs),
                    Row(
                      children: [
                        Icon(Icons.storefront_outlined, size: 16, color: AppColors.secondaryText),
                        const SizedBox(width: AppSpace.xs),
                        Text(
                          l10n.shop,
                          style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: AppSpace.md),
            if (account.isSelf)
              Text(
                l10n.you,
                style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
              )
            else
              FollowButton(
                compact: true,
                isFollowing: account.isFollowing,
                busy: busy,
                onPressed: onFollowTap,
              ),
          ],
        ),
      ),
    );
  }
}
