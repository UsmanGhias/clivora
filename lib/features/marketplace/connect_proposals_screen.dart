import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_service.dart';
import '../../core/auth/user_roles.dart';
import '../../core/services/marketplace/connect_credits.dart';
import '../../core/services/marketplace/connect_marketplace_service.dart';
import '../../core/theme/clivora_colors.dart';
import '../../core/utils/currency_formatter.dart';
import '../../shared/widgets/clivora_scaffold.dart';
import '../../shared/widgets/empty_state.dart';

class ConnectProposalsScreen extends ConsumerStatefulWidget {
  const ConnectProposalsScreen({super.key});

  @override
  ConsumerState<ConnectProposalsScreen> createState() =>
      _ConnectProposalsScreenState();
}

class _ConnectProposalsScreenState
    extends ConsumerState<ConnectProposalsScreen> {
  final _searchCtrl = TextEditingController();
  bool _loading = true;
  String? _busyId;
  String? _error;
  String _filter = 'all';
  String _sortBy = 'newest';
  final Set<String> _expandedIds = {};
  List<Map<String, dynamic>> _proposals = [];

  @override
  void initState() {
    super.initState();
    _loadProposals();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadProposals() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final user = ref.read(authStateProvider).valueOrNull;
      final isClient = isClientUser(user);
      final svc = ref.read(connectMarketplaceServiceProvider);
      final list = isClient
          ? await svc.fetchReceivedProposals()
          : await svc.fetchMyProposals();
      if (!mounted) return;
      setState(() {
        _proposals = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  String _bucketFor(String status) {
    final s = status.toLowerCase();
    if (s == 'accepted') return 'accepted';
    if (s == 'shortlisted') return 'shortlisted';
    if (s == 'viewed') return 'viewed';
    if (s == 'declined' || s == 'withdrawn') return 'declined';
    return 'pending';
  }

  Future<void> _handleAccept(Map<String, dynamic> row) async {
    final id = row['id'] as String;
    final amount = double.tryParse(row['amount']?.toString() ?? '1') ?? 1;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Accept Proposal & Create Escrow'),
        content: Text(
          'Accepting this bid will create a protected escrow milestone for \$${amount.toStringAsFixed(0)} at 0% platform fee.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: ClivoraColors.primary),
            child: const Text('Accept Bid'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() => _busyId = id);
    try {
      final svc = ref.read(connectMarketplaceServiceProvider);
      final acceptResult = await svc.acceptProposal(
        proposalId: id,
        clientUserId: row['to_user_id']?.toString() ?? '',
        freelancerUserId: row['from_user_id']?.toString() ?? '',
        amount: amount,
      );
      if (!mounted) return;
      final milestoneId = extractMilestoneIdFromAcceptResult(acceptResult);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Proposal accepted. Kickoff milestone ready for escrow.')),
      );
      _loadProposals();
      context.push(
        milestoneId != null
            ? '/connect/milestones?milestone=${Uri.encodeQueryComponent(milestoneId)}'
            : '/connect/milestones',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e'), backgroundColor: ClivoraColors.errorRed),
      );
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _handleAction(String id, bool shortlist) async {
    setState(() => _busyId = id);
    try {
      final svc = ref.read(connectMarketplaceServiceProvider);
      if (shortlist) {
        await svc.shortlistProposal(id);
      } else {
        await svc.declineProposal(id);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(shortlist ? 'Candidate shortlisted' : 'Proposal declined')),
      );
      _loadProposals();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e'), backgroundColor: ClivoraColors.errorRed),
      );
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _handleWithdraw(String id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Withdraw Proposal?'),
        content: const Text(
          'Are you sure you want to withdraw this proposal? The client will no longer be able to accept it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: ClivoraColors.errorRed),
            child: const Text('Withdraw'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _busyId = id);
    try {
      await ref.read(connectMarketplaceServiceProvider).withdrawProposal(id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Proposal withdrawn.')),
      );
      _loadProposals();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e'), backgroundColor: ClivoraColors.errorRed),
      );
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authStateProvider).valueOrNull;
    final isClient = isClientUser(user);
    final query = _searchCtrl.text.trim().toLowerCase();

    final counts = <String, int>{
      'all': _proposals.length,
      'pending': 0,
      'viewed': 0,
      'shortlisted': 0,
      'accepted': 0,
      'declined': 0,
    };
    for (final row in _proposals) {
      final bucket = _bucketFor(row['status'] as String? ?? 'pending');
      counts[bucket] = (counts[bucket] ?? 0) + 1;
    }

    final summary = summarizeMobileProposals(_proposals);
    final matching = _proposals.where((row) {
      final bucket = _bucketFor(row['status'] as String? ?? 'pending');
      if (_filter != 'all' && bucket != _filter) return false;
      if (query.isEmpty) return true;
      final hay = [
        row['resolved_title'],
        row['counterpart_name'],
        row['message'],
        row['client_name'],
      ].whereType<Object>().join(' ').toLowerCase();
      return hay.contains(query);
    }).toList();
    final filtered = sortMobileProposals(matching, _sortBy);

    return ClivoraScaffold(
      title: isClient ? 'Received Proposals' : 'My Proposals',
      showBackButton: true,
      action: IconButton(
        icon: const Icon(Icons.refresh),
        onPressed: _loading ? null : _loadProposals,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!, style: const TextStyle(color: ClivoraColors.errorRed)))
              : Column(
                  children: [
                    if (_proposals.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
                        child: Row(
                          children: [
                            Expanded(
                              child: _summaryPill(
                                context,
                                isClient ? 'Avg Bid' : 'Pipeline',
                                isClient
                                    ? '\$${summary.averageBid.toStringAsFixed(0)}'
                                    : '\$${(summary.activeVolume + summary.hiredVolume).toStringAsFixed(0)}',
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _summaryPill(
                                context,
                                isClient ? 'Hired' : 'Opened',
                                isClient
                                    ? '${summary.hiredCount} / ${summary.totalCount}'
                                    : '${summary.openedCount} / ${summary.totalCount}',
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _summaryPill(
                                context,
                                'Saved vs Upwork',
                                '+\$${(isClient ? summary.clientSavedVsUpwork : summary.freelancerSavedVsUpwork).toStringAsFixed(0)}',
                                highlight: true,
                              ),
                            ),
                          ],
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _searchCtrl,
                              onChanged: (_) => setState(() {}),
                              decoration: InputDecoration(
                                hintText: 'Search proposals, roles, or clients...',
                                prefixIcon: const Icon(Icons.search, size: 18),
                                isDense: true,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          DropdownButtonHideUnderline(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: Theme.of(context).dividerColor),
                              ),
                              child: DropdownButton<String>(
                                value: _sortBy,
                                isDense: true,
                                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                items: const [
                                  DropdownMenuItem(value: 'newest', child: Text('Newest')),
                                  DropdownMenuItem(value: 'lowest_bid', child: Text('Lowest bid')),
                                  DropdownMenuItem(value: 'fastest', child: Text('Fastest')),
                                  DropdownMenuItem(value: 'highest_bid', child: Text('Highest bid')),
                                ],
                                onChanged: (val) {
                                  if (val != null) setState(() => _sortBy = val);
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                      child: Row(
                        children: [
                          _filterChip('All (${counts['all']})', 'all'),
                          const SizedBox(width: 6),
                          _filterChip('Pending (${counts['pending']})', 'pending'),
                          const SizedBox(width: 6),
                          _filterChip('Viewed (${counts['viewed']})', 'viewed'),
                          const SizedBox(width: 6),
                          _filterChip('Shortlisted (${counts['shortlisted']})', 'shortlisted'),
                          const SizedBox(width: 6),
                          _filterChip('Hired (${counts['accepted']})', 'accepted'),
                          const SizedBox(width: 6),
                          _filterChip('Declined (${counts['declined']})', 'declined'),
                        ],
                      ),
                    ),
                    Expanded(
                      child: filtered.isEmpty
                          ? EmptyState(
                              icon: Icons.description_outlined,
                              message: isClient
                                  ? 'No matching proposals received yet.'
                                  : 'No matching proposals found.',
                            )
                          : RefreshIndicator(
                              onRefresh: _loadProposals,
                              child: ListView.separated(
                                padding: const EdgeInsets.all(16),
                                itemCount: filtered.length,
                                separatorBuilder: (_, _) => const SizedBox(height: 12),
                                itemBuilder: (context, i) {
                                  final row = filtered[i];
                                  final id = row['id'] as String;
                                  final status = row['status'] as String? ?? 'pending';
                                  final bucket = _bucketFor(status);
                                  final amount =
                                      double.tryParse(row['amount']?.toString() ?? '0') ?? 0;
                                  final currency = row['currency'] as String? ?? 'USD';
                                  final timeline = row['timeline_days']?.toString();
                                  final message = row['message'] as String? ?? '';
                                  final resolvedTitle =
                                      row['resolved_title'] as String? ?? 'Project Proposal';
                                  final counterpartName = row['counterpart_name'] as String? ??
                                      (isClient ? 'Freelancer' : 'Client');
                                  final budgetBand = row['budget_band'] as String?;
                                  final isViewed = row['is_viewed'] == true;
                                  final viewedAt = row['viewed_at']?.toString();
                                  final readReceipt = !isClient
                                      ? formatProposalReadReceipt(isViewed, viewedAt, status)
                                      : null;
                                  final breakdown = calculateProposalFeeBreakdown(amount);
                                  final isExpanded = _expandedIds.contains(id);
                                  final busy = _busyId == id;

                                  Color badgeBg = Colors.blueGrey.shade50;
                                  Color badgeText = Colors.blueGrey.shade800;
                                  if (bucket == 'accepted') {
                                    badgeBg = Colors.green.shade50;
                                    badgeText = Colors.green.shade800;
                                  } else if (bucket == 'shortlisted') {
                                    badgeBg = Colors.blue.shade50;
                                    badgeText = Colors.blue.shade800;
                                  } else if (bucket == 'viewed') {
                                    badgeBg = Colors.lightBlue.shade50;
                                    badgeText = Colors.lightBlue.shade800;
                                  } else if (bucket == 'declined') {
                                    badgeBg = Colors.red.shade50;
                                    badgeText = Colors.red.shade800;
                                  }

                                  final canWithdraw = !isClient &&
                                      (bucket == 'pending' ||
                                          bucket == 'viewed' ||
                                          bucket == 'shortlisted');

                                  return Container(
                                    padding: const EdgeInsets.all(16),
                                    decoration: BoxDecoration(
                                      color: Theme.of(context).cardColor,
                                      borderRadius: BorderRadius.circular(16),
                                      border: Border.all(color: Theme.of(context).dividerColor),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    resolvedTitle,
                                                    style: const TextStyle(
                                                      fontSize: 15,
                                                      fontWeight: FontWeight.w800,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 2),
                                                  Text(
                                                    formatProposalCounterpartLabel(
                                                      isClient: isClient,
                                                      status: status,
                                                      counterpartName: counterpartName,
                                                      isPublicJob: row['job_id'] != null,
                                                    ),
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      color: ClivoraColors.textSecondary,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Container(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 10,
                                                vertical: 4,
                                              ),
                                              decoration: BoxDecoration(
                                                color: badgeBg,
                                                borderRadius: BorderRadius.circular(20),
                                              ),
                                              child: Text(
                                                status.toUpperCase(),
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w700,
                                                  color: badgeText,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 10),
                                        Row(
                                          children: [
                                            Text(
                                              formatCurrency(
                                                amount,
                                                symbol: currencySymbol(currency),
                                              ),
                                              style: const TextStyle(
                                                fontSize: 18,
                                                fontWeight: FontWeight.w800,
                                                color: ClivoraColors.primaryDark,
                                              ),
                                            ),
                                            if (timeline != null && timeline.isNotEmpty) ...[
                                              const SizedBox(width: 10),
                                              Text(
                                                '· $timeline days',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: ClivoraColors.textSecondary,
                                                ),
                                              ),
                                            ],
                                            if (budgetBand != null && budgetBand.isNotEmpty) ...[
                                              const SizedBox(width: 8),
                                              Flexible(
                                                child: Text(
                                                  '· Budget: $budgetBand',
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    color: ClivoraColors.textSecondary,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        if (breakdown.grossMinor > 0) ...[
                                          const SizedBox(height: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 6,
                                            ),
                                            decoration: BoxDecoration(
                                              color: Colors.teal.shade50,
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                            child: Text(
                                              isClient
                                                  ? '0% Platform Fee · Freelancer receives 100%'
                                                  : '0% Fee · Save \$${breakdown.upworkSaved.toStringAsFixed(0)} vs Upwork / \$${breakdown.fiverrSaved.toStringAsFixed(0)} vs Fiverr',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: Colors.teal.shade900,
                                              ),
                                            ),
                                          ),
                                        ],
                                        if (readReceipt != null) ...[
                                          const SizedBox(height: 6),
                                          Row(
                                            children: [
                                              Icon(
                                                Icons.visibility_outlined,
                                                size: 14,
                                                color: Colors.lightBlue.shade800,
                                              ),
                                              const SizedBox(width: 5),
                                              Text(
                                                readReceipt,
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                  color: Colors.lightBlue.shade800,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                        if (message.isNotEmpty) ...[
                                          const SizedBox(height: 10),
                                          Text(
                                            message,
                                            maxLines: isExpanded ? null : 3,
                                            overflow: isExpanded
                                                ? TextOverflow.visible
                                                : TextOverflow.ellipsis,
                                            style: const TextStyle(fontSize: 13, height: 1.4),
                                          ),
                                          if (message.length > 130)
                                            TextButton(
                                              style: TextButton.styleFrom(
                                                padding: EdgeInsets.zero,
                                                minimumSize: const Size(0, 28),
                                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                              ),
                                              onPressed: () {
                                                setState(() {
                                                  if (isExpanded) {
                                                    _expandedIds.remove(id);
                                                  } else {
                                                    _expandedIds.add(id);
                                                  }
                                                });
                                              },
                                              child: Text(
                                                isExpanded ? 'Show less' : 'Read full pitch',
                                                style: const TextStyle(fontSize: 12),
                                              ),
                                            ),
                                        ],
                                        if (isClient &&
                                            (bucket == 'pending' ||
                                                bucket == 'viewed' ||
                                                bucket == 'shortlisted')) ...[
                                          const SizedBox(height: 14),
                                          Wrap(
                                            alignment: WrapAlignment.end,
                                            spacing: 8,
                                            runSpacing: 8,
                                            children: [
                                              OutlinedButton(
                                                onPressed:
                                                    busy ? null : () => _handleAction(id, false),
                                                style: OutlinedButton.styleFrom(
                                                  foregroundColor: ClivoraColors.textSecondary,
                                                  side: BorderSide(color: Colors.blueGrey.shade300),
                                                ),
                                                child: const Text('Decline'),
                                              ),
                                              if (bucket != 'shortlisted')
                                                OutlinedButton(
                                                  onPressed:
                                                      busy ? null : () => _handleAction(id, true),
                                                  style: OutlinedButton.styleFrom(
                                                    foregroundColor: ClivoraColors.primary,
                                                    side: const BorderSide(
                                                      color: ClivoraColors.primary,
                                                    ),
                                                  ),
                                                  child: const Text('Shortlist'),
                                                ),
                                              FilledButton(
                                                onPressed: busy ? null : () => _handleAccept(row),
                                                style: FilledButton.styleFrom(
                                                  backgroundColor: ClivoraColors.primary,
                                                ),
                                                child: const Text('Accept & Escrow'),
                                              ),
                                            ],
                                          ),
                                        ],
                                        if (canWithdraw) ...[
                                          const SizedBox(height: 12),
                                          Align(
                                            alignment: Alignment.centerRight,
                                            child: OutlinedButton(
                                              onPressed: busy ? null : () => _handleWithdraw(id),
                                              style: OutlinedButton.styleFrom(
                                                foregroundColor: ClivoraColors.errorRed,
                                                side: const BorderSide(
                                                  color: ClivoraColors.errorRed,
                                                ),
                                              ),
                                              child: Text(busy ? 'Working...' : 'Withdraw'),
                                            ),
                                          ),
                                        ],
                                        if (bucket == 'accepted') ...[
                                          const SizedBox(height: 12),
                                          Align(
                                            alignment: Alignment.centerRight,
                                            child: TextButton.icon(
                                              onPressed: () => context.push('/connect/milestones'),
                                              icon: const Icon(Icons.arrow_forward, size: 14),
                                              label: const Text('View Escrow Milestone'),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                    ),
                  ],
                ),
    );
  }

  Widget _summaryPill(
    BuildContext context,
    String label,
    String value, {
    bool highlight = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: highlight ? Colors.teal.shade50 : Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: highlight ? Colors.teal.shade200 : Theme.of(context).dividerColor,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: highlight ? Colors.teal.shade800 : ClivoraColors.textSecondary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: highlight ? Colors.teal.shade900 : ClivoraColors.primaryDark,
            ),
          ),
        ],
      ),
    );
  }

  Widget _filterChip(String label, String value) {
    final active = _filter == value;
    return ChoiceChip(
      label: Text(label),
      selected: active,
      onSelected: (_) => setState(() => _filter = value),
      selectedColor: ClivoraColors.primary.withValues(alpha: 0.15),
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
        color: active ? ClivoraColors.primaryDark : ClivoraColors.textSecondary,
      ),
    );
  }
}
