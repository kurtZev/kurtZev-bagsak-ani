import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/geo_point.dart';
import '../../models/nearby_store.dart';
import '../../services/api_service.dart';
import '../../services/location_service.dart';
import '../../services/map_service.dart';
import '../../services/store_service.dart';
import '../../services/subscription_service.dart';
import '../../widgets/map/location_picker_map.dart';
import '../../widgets/responsive_layout.dart';
import '../product/seller_shop_screen.dart';

/// Buyer store discovery: an interactive map of BagSakAni shops and farms with
/// a distance-sorted list beneath it.
///
/// Location is requested once, when the screen opens, and again only when the
/// buyer explicitly refreshes — the buyer is never tracked continuously. If
/// they decline, the map stays fully usable and simply loses distance sorting.
class NearbyStoresScreen extends StatefulWidget {
  const NearbyStoresScreen({super.key});

  @override
  State<NearbyStoresScreen> createState() => _NearbyStoresScreenState();
}

class _NearbyStoresScreenState extends State<NearbyStoresScreen> {
  // Existing BagSakAni palette.
  static const Color darkGreen = Color(0xFF175B2A);
  static const Color lightGreen = Color(0xFFEAF4EB);
  static const Color background = Color(0xFFF8FAF8);
  static const Color textDark = Color(0xFF26352B);
  static const Color softText = Color(0xFF6B756E);
  static const Color softBorder = Color(0xFFD9E5DC);

  final GlobalKey<LocationPickerMapState> _mapKey =
      GlobalKey<LocationPickerMapState>();
  final TextEditingController _searchController = TextEditingController();

  GeoPoint? _buyerLocation;
  StoreRadiusOption _radius = StoreRadiusOption.defaultOption;

  List<NearbyStore> _stores = [];
  NearbyStore? _selectedStore;

  bool _isLoadingStores = true;
  bool _isLocating = false;

  /// Shown as a dismissible banner when GPS is unavailable — the map keeps
  /// working, so this is never a blocking error.
  String? _locationNotice;

  /// A store-API failure, shown with a Retry action.
  String? _storeError;

  Timer? _searchDebounce;

  /// Guards against a slow response overwriting a newer one.
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _initialise();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  /// Resolves the buyer's position once, then loads the shops around it.
  Future<void> _initialise() async {
    await _resolveBuyerLocation(silent: true);
    await _loadStores();
  }

  // LOCATION
  Future<void> _resolveBuyerLocation({bool silent = false}) async {
    if (_isLocating) return;
    setState(() {
      _isLocating = true;
      if (!silent) _locationNotice = null;
    });

    try {
      final point = await locationService.getCurrentPoint();
      if (!mounted) return;
      setState(() {
        _buyerLocation = point;
        _locationNotice = null;
      });
      _mapKey.currentState?.moveTo(point, zoom: MapProviderConfig.areaZoom);
    } on LocationUnavailableException catch (e) {
      if (!mounted) return;
      // Manual browsing stays available, so this is a notice and not an error.
      setState(() {
        _locationNotice = e.state == LocationPermissionState.denied ||
                e.state == LocationPermissionState.deniedForever
            ? 'Location permission is required to find stores near you.\n'
                'You can still browse stores and manually explore the map.'
            : e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _locationNotice = 'Your location is unavailable right now. '
            'You can still browse stores and explore the map.';
      });
    } finally {
      if (mounted) setState(() => _isLocating = false);
    }
  }

  // STORES
  Future<void> _loadStores() async {
    final requestId = ++_requestId;
    setState(() {
      _isLoadingStores = true;
      _storeError = null;
    });

    try {
      final result = await storeService.fetchNearbyStores(
        origin: _buyerLocation,
        radiusKm: _radius.radiusKm,
        search: _searchController.text,
      );
      if (!mounted || requestId != _requestId) return;

      final origin = _buyerLocation;
      final stores = result.hasBuyerLocation || origin == null
          ? result.stores
          // The server could not measure distances, so do it locally rather
          // than showing an unsorted list.
          : (result.stores.map((s) => s.withDistanceFrom(origin)).toList()
            ..sort((a, b) => (a.distanceKm ?? 0).compareTo(b.distanceKm ?? 0)));

      setState(() {
        _stores = stores;
        _isLoadingStores = false;
        // Drop a preview whose store fell out of the new result set.
        if (_selectedStore != null &&
            !stores.any((s) => s.id == _selectedStore!.id)) {
          _selectedStore = null;
        }
      });
    } catch (e) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _isLoadingStores = false;
        _storeError = _friendlyError(e);
      });

      // Refreshing the plan lets ProGate swap this screen for the upgrade
      // prompt when the subscription really has lapsed.
      if (e is ApiException && e.statusCode == 403) {
        subscriptionService.refreshProStatus();
      }
    }
  }

  String _friendlyError(Object error) {
    if (error is UnauthorizedException) {
      return 'Your session expired. Please log in again to see nearby stores.';
    }
    if (error is NetworkException) {
      return 'No connection to the server. Please check your internet and try again.';
    }
    if (error is ApiException) {
      switch (error.statusCode) {
        case 403:
          // Pro lapsed while the screen was open. The backend is the
          // authority, so surface its reason rather than the cached plan.
          return error.message;
        case 500:
          return 'Something went wrong on our side. Please try again shortly.';
        default:
          return error.message;
      }
    }
    return 'Could not load nearby stores. Please try again.';
  }

  void _onSearchChanged(String _) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 450), _loadStores);
  }

  void _onRadiusChanged(StoreRadiusOption option) {
    if (option.label == _radius.label) return;
    setState(() => _radius = option);
    _loadStores();
  }

  Future<void> _refresh() async {
    await _resolveBuyerLocation();
    await _loadStores();
  }

  /// The map hands back the marker; its payload is the store it was built
  /// from, so no lookup by id is needed.
  void _onMarkerTapped(MapMarkerData marker) {
    final store = marker.payload;
    if (store is NearbyStore) _onStoreSelected(store);
  }

  void _onStoreSelected(NearbyStore store) {
    setState(() => _selectedStore = store);
    _mapKey.currentState?.moveTo(store.point, zoom: MapProviderConfig.defaultZoom);
  }

  /// Opens the shop page the rest of the app already uses — no duplicate
  /// store screen exists.
  void _viewStore(NearbyStore store) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SellerShopScreen(
          sellerId: store.id,
          sellerName: store.storeName,
          sellerLocation: store.address,
          sellerRating: store.rating,
          sellerImage: store.imageUrl ?? '',
        ),
      ),
    );
  }

  // BUILD
  @override
  Widget build(BuildContext context) {
    final isDesktop = Responsive.isDesktop(context);

    return Scaffold(
      backgroundColor: background,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: ResponsiveBreakpoints.desktopMaxWidth,
            ),
            child: Column(
              children: [
                _buildHeader(),
                _buildFilters(),
                if (_locationNotice != null) _buildLocationNotice(),
                Expanded(
                  child: isDesktop ? _buildWideLayout() : _buildNarrowLayout(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Desktop / tablet: map on the left, store list on the right.
  Widget _buildWideLayout() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(flex: 6, child: _buildMapCard()),
          const SizedBox(width: 16),
          Expanded(
            flex: 4,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildListHeading(),
                const SizedBox(height: 8),
                Expanded(child: _buildStoreList()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Mobile: map on top, store list below.
  Widget _buildNarrowLayout() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.34,
            child: _buildMapCard(),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: _buildListHeading(),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: _buildStoreList(),
          ),
        ),
      ],
    );
  }

  Widget _buildHeader() {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: softBorder, width: 1)),
      ),
      padding: const EdgeInsets.fromLTRB(4, 6, 12, 10),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.maybePop(context),
            splashRadius: 22,
            icon: const Icon(
              Icons.arrow_back_ios_new_rounded,
              color: darkGreen,
              size: 20,
            ),
          ),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Nearby Stores',
                  style: TextStyle(
                    color: darkGreen,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Stores and farms near you',
                  style: TextStyle(fontSize: 12, color: softText),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: _isLocating ? null : _refresh,
            splashRadius: 22,
            tooltip: 'Refresh my location',
            icon: _isLocating
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: darkGreen,
                    ),
                  )
                : const Icon(Icons.my_location, color: darkGreen, size: 21),
          ),
        ],
      ),
    );
  }

  Widget _buildFilters() {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: Column(
        children: [
          TextField(
            controller: _searchController,
            onChanged: _onSearchChanged,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _loadStores(),
            style: const TextStyle(fontSize: 13),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Search nearby stores',
              hintStyle: const TextStyle(fontSize: 12.5, color: softText),
              prefixIcon: const Icon(Icons.search, size: 19, color: softText),
              suffixIcon: _searchController.text.isEmpty
                  ? null
                  : IconButton(
                      splashRadius: 18,
                      icon: const Icon(Icons.close, size: 17, color: softText),
                      onPressed: () {
                        _searchController.clear();
                        _loadStores();
                      },
                    ),
              contentPadding: const EdgeInsets.symmetric(vertical: 11),
              filled: true,
              fillColor: background,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: softBorder),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: softBorder),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: darkGreen),
              ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 34,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: StoreRadiusOption.options.length,
              separatorBuilder: (context, index) => const SizedBox(width: 6),
              itemBuilder: (context, index) {
                final option = StoreRadiusOption.options[index];
                final isSelected = option.label == _radius.label;

                return ChoiceChip(
                  labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                  visualDensity: VisualDensity.compact,
                  selected: isSelected,
                  onSelected: (_) => _onRadiusChanged(option),
                  selectedColor: darkGreen,
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: softBorder),
                  label: Text(
                    option.label,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight:
                          isSelected ? FontWeight.bold : FontWeight.normal,
                      color: isSelected ? Colors.white : textDark,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocationNotice() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8E1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFFD54F)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.location_off_outlined,
              size: 18, color: Color(0xFFE65100)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _locationNotice!,
              style: const TextStyle(
                fontSize: 11.5,
                color: Color(0xFF795548),
                height: 1.35,
              ),
            ),
          ),
          TextButton(
            onPressed: _isLocating ? null : _refresh,
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFE65100),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text(
              'Retry',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMapCard() {
    return Stack(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: softBorder),
            ),
            clipBehavior: Clip.antiAlias,
            child: LocationPickerMap(
              key: _mapKey,
              initialLocation: _buyerLocation,
              currentLocation: _buyerLocation,
              showCurrentLocation: true,
              markers: _buildStoreMarkers(),
              onMarkerTap: _onMarkerTapped,
              // Browsing only: this map never picks a location.
              allowLocationSelection: false,
              showDeliveryMarker: false,
              allowCurrentLocation: false,
              initialZoom: MapProviderConfig.areaZoom,
            ),
          ),
        ),

        // Store preview for the tapped marker.
        if (_selectedStore != null)
          Positioned(
            left: 10,
            right: 10,
            bottom: 12,
            child: _buildStorePreviewCard(_selectedStore!),
          ),
      ],
    );
  }

  List<MapMarkerData> _buildStoreMarkers() {
    return _stores
        .map(
          (store) => MapMarkerData(
            id: '${store.id}',
            point: store.point,
            label: store.storeName,
            icon: Icons.storefront,
            isSelected: _selectedStore?.id == store.id,
            payload: store,
          ),
        )
        .toList();
  }

  Widget _buildListHeading() {
    final label = _isLoadingStores
        ? 'Nearby Stores'
        : 'Nearby Stores (${_stores.length})';

    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: textDark,
            ),
          ),
        ),
        if (_buyerLocation != null)
          const Text(
            'Nearest first',
            style: TextStyle(fontSize: 11, color: softText),
          ),
      ],
    );
  }

  Widget _buildStoreList() {
    if (_isLoadingStores && _stores.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: CircularProgressIndicator(color: darkGreen),
        ),
      );
    }

    if (_storeError != null) {
      return _buildErrorState();
    }

    if (_stores.isEmpty) {
      return _buildEmptyState();
    }

    return RefreshIndicator(
      color: darkGreen,
      onRefresh: _loadStores,
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 16),
        itemCount: _stores.length,
        separatorBuilder: (context, index) => const SizedBox(height: 10),
        itemBuilder: (context, index) => _buildStoreCard(_stores[index]),
      ),
    );
  }

  Widget _buildErrorState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_rounded, size: 40, color: softText),
            const SizedBox(height: 12),
            Text(
              _storeError!,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                color: softText,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: _loadStores,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Try Again'),
              style: OutlinedButton.styleFrom(
                foregroundColor: darkGreen,
                side: const BorderSide(color: darkGreen),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.storefront_outlined, size: 42, color: softText),
            const SizedBox(height: 12),
            const Text(
              'No nearby stores found.',
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: textDark,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Try increasing your search radius or explore the map to '
              'find other BagSakAni stores.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: softText, height: 1.4),
            ),
            if (_radius.radiusKm != null) ...[
              const SizedBox(height: 14),
              OutlinedButton(
                onPressed: () =>
                    _onRadiusChanged(StoreRadiusOption.options.last),
                style: OutlinedButton.styleFrom(
                  foregroundColor: darkGreen,
                  side: const BorderSide(color: darkGreen),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text('Show All Stores'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildStoreCard(NearbyStore store) {
    final isSelected = _selectedStore?.id == store.id;

    return InkWell(
      onTap: () => _onStoreSelected(store),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: isSelected ? darkGreen : softBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildStoreAvatar(store),
                const SizedBox(width: 10),
                Expanded(child: _buildStoreSummary(store)),
              ],
            ),
            if (store.description.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                store.description.trim(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  color: softText,
                  height: 1.35,
                ),
              ),
            ],
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 38,
              child: ElevatedButton(
                onPressed: () => _viewStore(store),
                style: ElevatedButton.styleFrom(
                  backgroundColor: darkGreen,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(11),
                  ),
                ),
                child: const Text(
                  'View Store',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStoreAvatar(NearbyStore store) {
    final image = store.imageUrl?.trim() ?? '';
    final isNetwork = image.startsWith('http://') || image.startsWith('https://');

    return Container(
      width: 46,
      height: 46,
      decoration: const BoxDecoration(color: lightGreen, shape: BoxShape.circle),
      clipBehavior: Clip.antiAlias,
      child: isNetwork
          ? Image.network(
              image,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stack) => const Icon(
                Icons.storefront,
                color: darkGreen,
                size: 22,
              ),
            )
          : const Icon(Icons.storefront, color: darkGreen, size: 22),
    );
  }

  Widget _buildStoreSummary(NearbyStore store) {
    final distance = store.distanceLabel;
    final hours = store.openingHoursLabel;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          store.storeName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: textDark,
          ),
        ),
        const SizedBox(height: 3),
        Row(
          children: [
            if (store.hasRating) ...[
              const Icon(Icons.star_rounded, size: 14, color: Color(0xFFF5A623)),
              const SizedBox(width: 2),
              Text(
                store.rating,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: textDark,
                ),
              ),
              const SizedBox(width: 8),
            ],
            if (distance.isNotEmpty)
              Flexible(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('📍 ', style: TextStyle(fontSize: 11)),
                    Flexible(
                      child: Text(
                        distance,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, color: softText),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        if (store.address.trim().isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(
            store.address.trim(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11.5, color: softText),
          ),
        ],
        if (hours.isNotEmpty) ...[
          const SizedBox(height: 3),
          Row(
            children: [
              const Icon(Icons.schedule, size: 12, color: softText),
              const SizedBox(width: 4),
              Text(
                hours,
                style: const TextStyle(fontSize: 11, color: softText),
              ),
            ],
          ),
        ],
      ],
    );
  }

  /// The card shown over the map when a marker is tapped.
  Widget _buildStorePreviewCard(NearbyStore store) {
    return Material(
      elevation: 3,
      borderRadius: BorderRadius.circular(14),
      color: Colors.white,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: softBorder),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildStoreAvatar(store),
                const SizedBox(width: 10),
                Expanded(child: _buildStoreSummary(store)),
                IconButton(
                  splashRadius: 18,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  icon: const Icon(Icons.close, size: 18, color: softText),
                  onPressed: () => setState(() => _selectedStore = null),
                ),
              ],
            ),
            if (store.description.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                store.description.trim(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  color: softText,
                  height: 1.35,
                ),
              ),
            ],
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 38,
              child: ElevatedButton(
                onPressed: () => _viewStore(store),
                style: ElevatedButton.styleFrom(
                  backgroundColor: darkGreen,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(11),
                  ),
                ),
                child: const Text(
                  'View Store',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
