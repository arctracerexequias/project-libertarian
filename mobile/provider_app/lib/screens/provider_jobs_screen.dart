import 'package:flutter/material.dart';
import 'package:shared_core/shared_core.dart';

/// Assigned provider work only; customers' request history is a separate flow.
class ProviderJobsScreen extends StatefulWidget {
  final Future<List<Job>> Function()? loadJobs;
  const ProviderJobsScreen({super.key, this.loadJobs});

  @override
  State<ProviderJobsScreen> createState() => _ProviderJobsScreenState();
}

class _ProviderJobsScreenState extends State<ProviderJobsScreen> {
  List<Job> _jobs = [];
  bool _loading = true;
  String? _error;
  int _filter = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final List<Job> jobs;
      if (widget.loadJobs != null) {
        jobs = await widget.loadJobs!();
      } else {
        final response =
            await NetworkService().dio.get('/marketplace/jobs/provider/jobs');
        if (response.statusCode != 200) throw StateError('Jobs unavailable');
        jobs = (response.data['jobs'] as List)
            .map((value) => Job.fromJson(value))
            .toList();
      }
      if (!mounted) return;
      setState(() {
        _jobs = jobs;
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Could not load your jobs. Please retry.';
        });
      }
    }
  }

  bool _isActive(Job job) => const [
        JobStatus.accepted,
        JobStatus.enRoute,
        JobStatus.inProgress,
        JobStatus.disputed
      ].contains(job.status);

  String _status(JobStatus status) {
    switch (status) {
      case JobStatus.accepted:
        return 'Accepted';
      case JobStatus.enRoute:
        return 'En route';
      case JobStatus.inProgress:
        return 'In progress';
      case JobStatus.completed:
        return 'Completed';
      case JobStatus.cancelled:
        return 'Cancelled';
      case JobStatus.disputed:
        return 'Disputed';
      default:
        return status.name;
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = _jobs
        .where((job) => _filter == 0
            ? _isActive(job)
            : _filter == 1
                ? job.status == JobStatus.completed
                : job.status == JobStatus.cancelled)
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('My Jobs'), actions: [
        IconButton(
            tooltip: 'Refresh jobs',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh)),
      ]),
      body: Column(children: [
        Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: List.generate(
                    3,
                    (index) => ChoiceChip(
                          label: Text(const [
                            'Active',
                            'Completed',
                            'Cancelled'
                          ][index]),
                          selected: _filter == index,
                          onSelected: (_) => setState(() => _filter = index),
                        )))),
        if (_loading) const LinearProgressIndicator(),
        Expanded(
            child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              children: [
                if (_error != null) ...[
                  Text(_error!, textAlign: TextAlign.center),
                  TextButton(onPressed: _load, child: const Text('Retry')),
                ] else if (!_loading && visible.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 40),
                    child: Column(children: [
                      const Icon(Icons.work_outline, size: 48),
                      const SizedBox(height: 16),
                      Text(
                          const [
                            'No active jobs yet',
                            'No completed jobs yet',
                            'No cancelled jobs'
                          ][_filter],
                          style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 8),
                      Text(
                          _filter == 0
                              ? 'Find opportunities in Discover or follow up on your Offers.'
                              : 'Your assigned jobs will appear here as their status changes.',
                          textAlign: TextAlign.center),
                    ]),
                  ),
                for (final job in visible)
                  Card(
                      child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () async {
                      await Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => JobDetailScreen(job: job)));
                      if (mounted) await _load();
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(_status(job.status),
                                style: TextStyle(
                                    color:
                                        Theme.of(context).colorScheme.primary,
                                    fontWeight: FontWeight.bold)),
                            const SizedBox(height: 8),
                            Text(job.title,
                                style: Theme.of(context).textTheme.titleMedium),
                            const SizedBox(height: 4),
                            Text(job.category),
                            const SizedBox(height: 12),
                            const Text(
                                'Open service details, payment status, and job actions'),
                          ]),
                    ),
                  )),
              ]),
        )),
      ]),
    );
  }
}
