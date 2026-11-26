import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../cloud/supabase_auth_helper.dart';

class GeneratedInvoiceItem {
  const GeneratedInvoiceItem({
    required this.description,
    required this.rate,
    required this.quantity,
    required this.amount,
    this.category = 'Service',
  });

  final String description;
  final double rate;
  final double quantity;
  final double amount;
  final String category;

  Map<String, dynamic> toJson() => {
        'description': description,
        'rate': rate,
        'quantity': quantity,
        'amount': amount,
        'category': category,
      };

  factory GeneratedInvoiceItem.fromJson(Map<String, dynamic> json) {
    final qty = (json['quantity'] as num?)?.toDouble() ?? 1.0;
    final rate = (json['rate'] as num?)?.toDouble() ?? 0.0;
    final amt = (json['amount'] as num?)?.toDouble() ?? (qty * rate);
    return GeneratedInvoiceItem(
      description: json['description']?.toString() ?? 'Consulting & Implementation',
      rate: rate,
      quantity: qty,
      amount: amt,
      category: json['category']?.toString() ?? 'Service',
    );
  }
}

class GeneratedJobScope {
  const GeneratedJobScope({
    required this.title,
    required this.summary,
    required this.skills,
    required this.budgetBand,
  });

  final String title;
  final String summary;
  final String skills;
  final String budgetBand;

  Map<String, dynamic> toJson() => {
        'title': title,
        'summary': summary,
        'skills': skills,
        'budget_band': budgetBand,
      };

  factory GeneratedJobScope.fromJson(Map<String, dynamic> json) {
    return GeneratedJobScope(
      title: json['title']?.toString() ?? 'Custom Software Development',
      summary: json['summary']?.toString() ?? '',
      skills: json['skills']?.toString() ?? 'React, TypeScript, Next.js',
      budgetBand: json['budget_band']?.toString() ?? '\$500-1,500',
    );
  }
}

/// Authenticated server-proxied AI assistant for Clivora Mobile.
/// Never bundles model API keys inside the client binary; routes requests
/// through `/api/ai/assistant` with the user's verified Supabase session.
class GeminiAssistantService {
  static const _assistantEndpoint = 'https://clivora.io/api/ai/assistant';

  /// Sanitizes text to remove em-dashes and en-dashes per CLIVORA standards.
  static String sanitizeDashes(String text) {
    return text.replaceAll('\u2014', '-').replaceAll('\u2013', '-');
  }

  Future<Map<String, dynamic>?> _postAssistantAction(
    Map<String, dynamic> payload,
  ) async {
    try {
      final token = SupabaseAuthHelper.client.auth.currentSession?.accessToken;
      final res = await http
          .post(
            Uri.parse(_assistantEndpoint),
            headers: {
              'Content-Type': 'application/json',
              if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
            },
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 12));

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          return decoded;
        }
      } else {
        debugPrint('[GeminiAssistant] Proxy HTTP ${res.statusCode}');
      }
    } catch (e) {
      debugPrint('[GeminiAssistant] Server proxy error: $e');
    }
    return null;
  }

  /// Generates a structured, high-conversion project proposal.
  Future<String> generateProposal({
    required String clientName,
    required String projectTitle,
    required double budget,
    required String currency,
    required String timeline,
    required String scopeDetails,
    String? freelancerName,
  }) async {
    final sender = (freelancerName != null && freelancerName.trim().isNotEmpty)
        ? freelancerName.trim()
        : 'Consultant & Architect';

    final response = await _postAssistantAction({
      'action': 'proposal',
      'clientName': clientName,
      'projectTitle': projectTitle,
      'budget': budget,
      'currency': currency,
      'timeline': timeline,
      'scopeDetails': scopeDetails,
      'freelancerName': sender,
    });

    final proposal = response?['proposal']?.toString();
    if (proposal != null && proposal.trim().isNotEmpty) {
      return sanitizeDashes(proposal.trim());
    }

    // Offline / Network fallback template
    return sanitizeDashes('''# Proposal: $projectTitle
Prepared for: $clientName
Lead: $sender

## 1. Executive Summary
This proposal outlines the implementation plan and delivery structure for $projectTitle. The objective is delivering production-ready, verified software matching the agreed requirements on schedule.

## 2. Scope of Work & Deliverables
- Technical design and specification review
- Implementation: $scopeDetails
- Verification, automated tests, and client review handoff

## 3. Milestones & Timeline
- Milestone 1: Requirements confirmation and foundation ($timeline)
- Milestone 2: Core feature delivery and review
- Milestone 3: Final acceptance and project deployment

## 4. Investment & Commercial Terms
- Total Agreed Fee: $currency ${budget.toStringAsFixed(2)}
- Platform Deal Fee: \$0 (Paid directly to freelancer via CLIVORA)
- Payment Schedule: 50% milestone upon kickoff, 50% on final acceptance

## 5. Next Steps
Reply directly on CLIVORA or accept the linked project milestone to initiate the kickoff.
''');
  }

  /// Parses unstructured scope text into typed invoice line items.
  Future<List<GeneratedInvoiceItem>> generateInvoiceLineItems({
    required String projectScope,
    required double targetBudget,
    String currency = 'USD',
  }) async {
    final response = await _postAssistantAction({
      'action': 'invoice_items',
      'projectScope': projectScope,
      'targetBudget': targetBudget,
      'currency': currency,
    });

    final rawItems = response?['items'];
    if (rawItems is List && rawItems.isNotEmpty) {
      try {
        final items = rawItems
            .whereType<Map>()
            .map((e) => GeneratedInvoiceItem.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        if (items.isNotEmpty) return items;
      } catch (e) {
        debugPrint('[GeminiAssistant] Failed to parse server invoice items: $e');
      }
    }

    // Deterministic fallback line items
    final half = targetBudget / 2;
    return [
      GeneratedInvoiceItem(
        description: sanitizeDashes('Primary Implementation: $projectScope'),
        rate: half,
        quantity: 1,
        amount: half,
        category: 'Services',
      ),
      GeneratedInvoiceItem(
        description: 'Quality Assurance, Deployment & Delivery Verification',
        rate: targetBudget - half,
        quantity: 1,
        amount: targetBudget - half,
        category: 'Delivery',
      ),
    ];
  }

  /// Generates an executive business health briefing based on local data.
  Future<String> generateBusinessBriefing({
    required double monthlyRevenue,
    required int overdueCount,
    required double overdueTotal,
    required int activeProjects,
    required int completedProjects,
    String currency = 'USD',
  }) async {
    final response = await _postAssistantAction({
      'action': 'health_briefing',
      'monthlyRevenue': monthlyRevenue,
      'overdueCount': overdueCount,
      'overdueTotal': overdueTotal,
      'activeProjects': activeProjects,
      'completedProjects': completedProjects,
      'currency': currency,
    });

    final briefing = response?['briefing']?.toString();
    if (briefing != null && briefing.trim().isNotEmpty) {
      return sanitizeDashes(briefing.trim());
    }

    return sanitizeDashes('''- Cash Flow: Billed $currency ${monthlyRevenue.toStringAsFixed(2)} this cycle. Follow up promptly on $overdueCount overdue invoice${overdueCount == 1 ? '' : 's'}.
- Delivery Velocity: You have $activeProjects active project${activeProjects == 1 ? '' : 's'} in progress. Prioritize the highest-value milestone.
- Deal Retained Rate: Zero platform fees on negotiated CLIVORA contracts protects 100% of your earnings.
''');
  }

  /// Generates a structured client job posting and scope breakdown.
  Future<GeneratedJobScope> generateJobScope({
    required String rawIdea,
    String? category,
    String? targetBudget,
  }) async {
    final response = await _postAssistantAction({
      'action': 'job_scope',
      'rawIdea': rawIdea,
      'category': category ?? 'Custom Software',
      'targetBudget': targetBudget ?? '\$500-1,500',
    });

    final rawScope = response?['jobScope'];
    if (rawScope is Map) {
      final scopeMap = Map<String, dynamic>.from(rawScope);
      return GeneratedJobScope(
        title: sanitizeDashes(scopeMap['title']?.toString() ?? 'Custom Software Development'),
        summary: sanitizeDashes(scopeMap['summary']?.toString() ?? rawIdea),
        skills: sanitizeDashes(scopeMap['skills']?.toString() ?? 'React, TypeScript, Next.js'),
        budgetBand: scopeMap['budget_band']?.toString() ?? (targetBudget ?? '\$500-1,500'),
      );
    }

    final fallbackTitle = sanitizeDashes(rawIdea.length > 45 ? '${rawIdea.substring(0, 42)}...' : rawIdea);
    final fallbackSummary = sanitizeDashes('''Project Overview:
$rawIdea

Scope & Deliverables:
- Technical design and implementation matching agreed requirements
- Integration testing, quality assurance, and responsive design verification
- Codebase documentation and deployment handoff

Phased Milestones:
- Milestone 1: Requirements sign-off and environment setup
- Milestone 2: Core feature development and demo
- Milestone 3: Final verification and production release

Note: CLIVORA charges 0% platform commissions. 100% of payouts go directly to your hired engineer.''');

    return GeneratedJobScope(
      title: fallbackTitle,
      summary: fallbackSummary,
      skills: 'React, TypeScript, Next.js, PostgreSQL',
      budgetBand: targetBudget ?? '\$500-1,500',
    );
  }
}
