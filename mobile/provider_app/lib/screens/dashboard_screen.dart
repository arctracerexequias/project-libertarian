import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_core/shared_core.dart';

class DashboardScreen extends StatefulWidget {
  final ValueNotifier<int>? refreshSignal;
  const DashboardScreen({super.key, this.refreshSignal});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final _authService = AuthService();
  final _dispatchService = DispatchService();
  final _boostService = BoostService();
  final MapController _mapController = MapController();
  List<Job> _availableJobs = [];
  List<Job> _activeJobs = [];
  List<LatLng> _partnerLocations = [];
  bool _isTracking = false;
  bool _isLoading = true;
  String? _loadError;
  bool _hasLocation = false;
  bool _mapReady = false;
  UserProfile? _profile;
  LatLng _currentLocation = const LatLng(0, 0);
  Timer? _trackingTimer;
  bool _isActionLoading = false;
  int _refreshVersion = 0;

  @override
  void initState() {
    super.initState();
    widget.refreshSignal?.addListener(_loadAll);
    _loadAll();
  }

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_loadAll);
    _trackingTimer?.cancel();
    _mapController.dispose();
    super.dispose();
  }

  double _serviceRadius = 2000.0; // Standard 2km range as requested

  Future<List<Job>> _fetchJobs(String path,
      {double? lat, double? lng, double? radius}) async {
    final response = await NetworkService().dio.get(path, queryParameters: {
      if (lat != null) 'lat': lat,
      if (lng != null) 'lng': lng,
      if (radius != null) 'radius': radius,
    });
    if (response.statusCode != 200) throw StateError('Jobs unavailable');
    return (response.data['jobs'] as List)
        .map((value) => Job.fromJson(value))
        .toList();
  }

  Future<void> _loadAll() async {
    if (!mounted) return;
    final version = ++_refreshVersion;
    setState(() {
      _isLoading = true;
      _loadError = null;
    });
    try {
      final profile = await _authService.getProfile();
      if (!mounted || version != _refreshVersion) return;
      if (profile == null) {
        setState(() {
          _isLoading = false;
          _loadError = 'Could not load your provider profile. Please retry.';
        });
        return;
      }
      final position = await _dispatchService.getCurrentPosition();
      if (!mounted || version != _refreshVersion) return;
      final deviceLocation = position == null
          ? null
          : LatLng(position.latitude, position.longitude);
      // Fixed coverage uses saved locations; roam requires a real device location.
      final center = profile.isRoamBoostActive
          ? deviceLocation
          : profile.primaryLocation ?? deviceLocation;
      final radius = profile.isRoamBoostActive
          ? 2000.0
          : profile.isCoverageBoostActive
              ? 4000.0
              : 2000.0;
      final jobs = <Job>[];
      if (center != null) {
        jobs.addAll(await _fetchJobs('/marketplace/jobs/',
            lat: center.latitude, lng: center.longitude, radius: radius));
        if (!profile.isRoamBoostActive &&
            profile.isCoverageBoostActive &&
            profile.secondaryLocation != null) {
          final secondary = profile.secondaryLocation!;
          final extra = await _fetchJobs('/marketplace/jobs/',
              lat: secondary.latitude,
              lng: secondary.longitude,
              radius: radius);
          for (final job in extra) {
            if (!jobs.any((existing) => existing.id == job.id)) jobs.add(job);
          }
        }
      }
      final assigned = await _fetchJobs('/marketplace/jobs/provider/jobs');
      final partners = center == null
          ? <LatLng>[]
          : await _dispatchService.getPartners(
              center.latitude, center.longitude, '');
      if (!mounted || version != _refreshVersion) return;
      setState(() {
        _profile = profile;
        _hasLocation = center != null;
        if (center != null) _currentLocation = center;
        _serviceRadius = radius;
        _partnerLocations = partners;
        _availableJobs = jobs
            .where((job) =>
                (job.status == JobStatus.published ||
                    job.status == JobStatus.bidding) &&
                (profile.skills.isEmpty ||
                    profile.skills.contains(job.category.split(' > ')[0])))
            .toList();
        _activeJobs = assigned
            .where((job) =>
                job.status == JobStatus.accepted ||
                job.status == JobStatus.enRoute ||
                job.status == JobStatus.inProgress)
            .toList();
        _isLoading = false;
      });
      if (_mapReady && center != null) _mapController.move(center, 14);
    } catch (_) {
      if (mounted && version == _refreshVersion) {
        setState(() {
          _isLoading = false;
          _loadError = 'Unable to refresh your workspace. Please retry.';
        });
      }
    }
  }

  void _showBoostDialog() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
      builder: (context) => Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.all(24),
        child: SingleChildScrollView(
            child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Provider Boosts',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            const Text('Supercharge your reach and find more jobs.',
                style: TextStyle(color: Colors.grey)),
            const SizedBox(height: 24),
            _buildBoostOption(
              icon: Icons.map,
              title: 'Expand Coverage Area',
              subtitle: 'Adds 2km to your primary & secondary locations.',
              price: '₱199/week',
              isActive: _profile?.isCoverageBoostActive ?? false,
              onTap: () => _purchaseBoost('coverage'),
            ),
            const SizedBox(height: 16),
            _buildBoostOption(
              icon: Icons.directions_run,
              title: 'Roam Mode',
              subtitle: 'Find jobs within 2km of your real-time location.',
              price: '₱299/week',
              isActive: _profile?.isRoamBoostActive ?? false,
              onTap: () => _purchaseBoost('roam'),
            ),
            const SizedBox(height: 24),
          ],
        )),
      ),
    );
  }

  Widget _buildBoostOption({
    required IconData icon,
    required String title,
    required String subtitle,
    required String price,
    required bool isActive,
    required VoidCallback onTap,
  }) {
    return Material(
      color: isActive ? Colors.green.shade50 : Colors.white,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
              color: isActive ? Colors.green : Colors.grey.shade300)),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: isActive ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 8),
            Text(title,
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            Text(subtitle),
            const SizedBox(height: 8),
            Text(isActive ? 'Active' : price,
                style: const TextStyle(
                    fontWeight: FontWeight.bold, color: Colors.green)),
          ]),
        ),
      ),
    );
  }

  void _purchaseBoost(String type) async {
    Navigator.pop(context); // Close sheet
    if (_isActionLoading) return;
    final cost = type == 'coverage' ? 199 : 299;
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
              title: const Text('Activate provider boost?'),
              content: Text(
                  '₱$cost will be deducted from your available wallet balance for seven days. This does not fund your wallet.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialogContext, false),
                    child: const Text('Cancel')),
                FilledButton(
                    onPressed: () => Navigator.pop(dialogContext, true),
                    child: Text('Activate for ₱$cost')),
              ],
            ));
    if (!mounted || confirmed != true) return;
    setState(() => _isActionLoading = true);

    bool success = false;
    if (type == 'coverage') {
      success = await _boostService.purchaseCoverageBoost();
    } else {
      success = await _boostService.purchaseRoamBoost();
    }

    if (!mounted) return;
    setState(() => _isActionLoading = false);

    if (success) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                '${type == 'coverage' ? 'Coverage' : 'Roam'} boost activated!'),
            backgroundColor: Colors.green),
      );
      _loadAll();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Failed to activate boost. Please try again.')),
      );
    }
  }

  void _toggleTracking() async {
    if (!_isTracking) {
      final pos = await _dispatchService.getCurrentPosition();
      if (!mounted) return;
      if (pos != null) {
        setState(() {
          _isTracking = true;
          if (_profile?.isRoamBoostActive == true) {
            _currentLocation = LatLng(pos.latitude, pos.longitude);
          }
        });
        if (_mapReady) _mapController.move(_currentLocation, 14.0);
        _startLocationReporting();
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text(
                    'Cannot enable tracking: Location permission denied or unavailable.')),
          );
        }
      }
    } else {
      setState(() => _isTracking = false);
      _trackingTimer?.cancel();
    }
  }

  void _startLocationReporting() {
    _trackingTimer = Timer.periodic(const Duration(seconds: 10), (_) async {
      if (!_isTracking) return;
      final pos = await _dispatchService.getCurrentPosition();
      if (pos != null && _profile != null) {
        await _dispatchService.updateLocation(_profile!.id, pos);
        if (mounted) {
          setState(() {
            if (_profile?.isRoamBoostActive == true) {
              _currentLocation = LatLng(pos.latitude, pos.longitude);
            }
          });
          if (_mapReady) _mapController.move(_currentLocation, 14.0);
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('ICHTHYS',
            style: TextStyle(letterSpacing: 3, fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
              icon: const Icon(Icons.rocket_launch_outlined),
              tooltip: 'Provider boosts',
              onPressed: _isActionLoading ? null : _showBoostDialog),
          IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Refresh workspace',
              onPressed: _isLoading ? null : _loadAll),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadAll,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: Column(
            children: [
              if (_isLoading) const LinearProgressIndicator(),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 4),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          _profile == null
                              ? 'Your provider workspace'
                              : 'Welcome, ${_profile!.fullName}',
                          style: Theme.of(context).textTheme.headlineSmall),
                      const SizedBox(height: 8),
                      const Text(
                          'Find work, manage your offers, and keep customers updated.'),
                    ]),
              ),
              if (_loadError != null)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(children: [
                    Text(_loadError!),
                    TextButton(onPressed: _loadAll, child: const Text('Retry'))
                  ]),
                ),
              SwitchListTile(
                title: const Text('Share live location'),
                subtitle: const Text(
                    'While this app is open, send location updates for dispatch and assigned jobs.'),
                value: _isTracking,
                onChanged: (_) => _toggleTracking(),
              ),
              _buildEarningsCard(context),
              if (_profile?.coverageBoostExpiry?.isAfter(DateTime.now()) ==
                  true)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: SwitchListTile(
                    title: const Text('Expand Coverage Area',
                        style: TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 14)),
                    subtitle: const Text('Search +2km around fixed locations',
                        style: TextStyle(fontSize: 12)),
                    value: _profile!.coverageBoostEnabled,
                    activeThumbColor: Colors.orange,
                    onChanged: (val) async {
                      final success =
                          await _boostService.toggleCoverageBoost(val);
                      if (!mounted) return;
                      if (!success) {
                        ScaffoldMessenger.of(this.context).showSnackBar(
                            const SnackBar(
                                content: Text(
                                    'Could not update coverage. Please retry.')));
                      }
                      await _loadAll();
                    },
                  ),
                ),
              if (_profile?.isRoamBoostActive == true)
                Container(
                  margin:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.orange.shade50,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.orange.shade200),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.directions_run, color: Colors.orange),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Roam Mode Active: Searching 2km around your real-time location.',
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: Colors.orange),
                        ),
                      ),
                    ],
                  ),
                ),
              _buildActiveJobsSection(),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                        'Discovery range: ${(_serviceRadius / 1000).toStringAsFixed(0)} km',
                        style: const TextStyle(fontWeight: FontWeight.bold))),
              ),
              if (!_hasLocation && !_isLoading)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                      'Enable location or save your primary service location in Profile to find nearby work.'),
                ),
              if (_hasLocation) _buildMapSection(),
              _buildJobsList(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMapSection() {
    return Container(
      height: 200,
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
            color: _isTracking ? Colors.green : Colors.grey, width: 2),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: _currentLocation,
            initialZoom: 14.0,
            onMapReady: () {
              _mapReady = true;
              _mapController.move(_currentLocation, 14);
            },
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.service_marketplace.provider_app',
            ),
            CircleLayer<Object>(
              circles: [
                CircleMarker<Object>(
                  point: _currentLocation,
                  radius: _serviceRadius,
                  useRadiusInMeter: true,
                  color: Colors.blue.withValues(alpha: 0.15),
                  borderColor: Colors.blue,
                  borderStrokeWidth: 2,
                ),
                // Privacy Partners (Semi-transparent circles)
                ..._partnerLocations.map((loc) => CircleMarker<Object>(
                      point: loc,
                      radius: 500, // 500m radius for partners
                      useRadiusInMeter: true,
                      color: Colors.indigo.withValues(alpha: 0.1),
                      borderColor: Colors.indigo.withValues(alpha: 0.3),
                      borderStrokeWidth: 1,
                    )),
              ],
            ),
            MarkerLayer(
              markers: [
                Marker(
                  point: _currentLocation,
                  child: const Icon(Icons.navigation,
                      color: Colors.blue, size: 30),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEarningsCard(BuildContext context) {
    final profile = _profile;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      margin: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary,
        borderRadius: BorderRadius.circular(20),
      ),
      child: DefaultTextStyle(
        style: const TextStyle(color: Colors.white, fontSize: 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Recorded Service Value'),
          const SizedBox(height: 8),
          Text(
              profile == null
                  ? '—'
                  : '₱${profile.totalAccumulatedAmount.toStringAsFixed(2)}',
              style:
                  const TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          Wrap(spacing: 20, runSpacing: 8, children: [
            Text('Completed jobs: ${profile?.completedJobsCount ?? '—'}'),
            Text(
                'Rating: ${profile?.averageRating.toStringAsFixed(1) ?? '—'} ★'),
          ]),
          const SizedBox(height: 12),
          const Text(
              'Recorded service totals are not a bank payout confirmation.'),
          if (profile != null) ...[
            const Divider(color: Colors.white38, height: 32),
            if (profile.isTier1Unlocked)
              const Text('TIER 1 PRO')
            else ...[
              const Text('Next tier progress'),
              const SizedBox(height: 12),
              _buildTierRequirement(
                  '10 completed jobs', profile.completedJobsCount / 10),
              _buildTierRequirement(
                  '4.2 star rating', profile.averageRating / 4.2),
              _buildTierRequirement('₱10,000 service value',
                  profile.totalAccumulatedAmount / 10000),
            ],
          ],
        ]),
      ),
    );
  }

  Widget _buildTierRequirement(String label, double progress) {
    final value = progress.clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('$label · ${(value * 100).toInt()}%'),
        const SizedBox(height: 6),
        LinearProgressIndicator(
            value: value, color: Colors.white, backgroundColor: Colors.white24),
      ]),
    );
  }

  Widget _buildJobsList() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.all(16.0),
          child: Text('Opportunities Near You',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        ),
        _availableJobs.isEmpty
            ? const Center(
                child: Padding(
                    padding: EdgeInsets.all(20.0),
                    child: Text('No matching jobs found.')))
            : ListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: _availableJobs.length,
                itemBuilder: (context, index) {
                  final job = _availableJobs[index];
                  return Card(
                    margin:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: ListTile(
                      title: Text(
                        job.title,
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            job.category,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ],
                      ),
                      trailing: Text(
                        '₱${job.maxBudget?.toStringAsFixed(2) ?? "N/A"}',
                        style: const TextStyle(
                            color: Colors.green, fontWeight: FontWeight.bold),
                      ),
                      onTap: () async {
                        final refresh = await Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (context) => JobDetailScreen(job: job)),
                        );
                        if (refresh == true) {
                          _loadAll();
                        }
                      },
                    ),
                  );
                },
              ),
      ],
    );
  }

  Color _getStatusColor(JobStatus status) {
    switch (status) {
      case JobStatus.accepted:
        return Colors.green;
      case JobStatus.enRoute:
        return Colors.blue;
      case JobStatus.inProgress:
        return Colors.orange.shade800;
      default:
        return Colors.grey;
    }
  }

  IconData _getStatusIcon(JobStatus status) {
    switch (status) {
      case JobStatus.accepted:
        return Icons.handshake;
      case JobStatus.enRoute:
        return Icons.directions_run;
      case JobStatus.inProgress:
        return Icons.engineering;
      default:
        return Icons.work_outline;
    }
  }

  String _getStatusText(JobStatus status) {
    switch (status) {
      case JobStatus.accepted:
        return 'Accepted';
      case JobStatus.enRoute:
        return 'En Route';
      case JobStatus.inProgress:
        return 'In Progress';
      default:
        return status.name.toUpperCase();
    }
  }

  Widget _buildActiveJobsSection() {
    if (_activeJobs.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding:
              EdgeInsets.only(left: 16.0, right: 16.0, top: 8.0, bottom: 8.0),
          child: Text(
            'My Active Jobs',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        ListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: _activeJobs.length,
          itemBuilder: (context, index) {
            final job = _activeJobs[index];
            final statusColor = _getStatusColor(job.status);
            final statusIcon = _getStatusIcon(job.status);
            final statusText = _getStatusText(job.status);

            return Container(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: Theme.of(context).cardColor,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.06),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
                border: Border.all(
                  color: statusColor.withValues(alpha: 0.3),
                  width: 1.5,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  onTap: () async {
                    final refresh = await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => JobDetailScreen(job: job),
                      ),
                    );
                    if (refresh == true) {
                      _loadAll();
                    }
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: statusColor.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(statusIcon,
                                        color: statusColor, size: 14),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        statusText,
                                        style: TextStyle(
                                          color: statusColor,
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            Text(
                              '₱${job.maxBudget?.toStringAsFixed(2) ?? "N/A"}',
                              style: const TextStyle(
                                color: Colors.green,
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          job.title,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          job.category,
                          style: TextStyle(
                            color: Colors.grey.shade600,
                            fontSize: 13,
                          ),
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            const Icon(Icons.info_outline,
                                size: 14, color: Colors.blue),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                job.status == JobStatus.accepted
                                    ? 'Review payment status and service details before travelling.'
                                    : 'Active job. Tap to update status or open chat.',
                                style: const TextStyle(
                                    fontSize: 12, color: Colors.blue),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
