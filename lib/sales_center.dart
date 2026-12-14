import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:excel/excel.dart' show Excel, TextCellValue;
import 'package:file_picker/file_picker.dart';
import 'package:file_saver/file_saver.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'customer_directory.dart' show upsertCustomerRecord;
import 'growth_agent.dart';
import 'marketing_dashboard.dart';
import 'sales_commerce.dart';
import 'trash_center.dart';

const _leadStages = <String>[
  'New',
  'Review',
  'Qualified',
  'Assigned',
  'Contacted',
  'Responded',
  'Meeting',
  'Quotation',
  'Won',
  'Lost',
  'Do Not Contact',
];

const _tenderStatuses = <String>[
  'New',
  'Review',
  'Pursue',
  'No Bid',
  'Preparing',
  'Submitted',
  'Won',
  'Lost',
];

const _indiaStates = <String>[
  'Andhra Pradesh',
  'Arunachal Pradesh',
  'Assam',
  'Bihar',
  'Chhattisgarh',
  'Goa',
  'Gujarat',
  'Haryana',
  'Himachal Pradesh',
  'Jharkhand',
  'Karnataka',
  'Kerala',
  'Madhya Pradesh',
  'Maharashtra',
  'Manipur',
  'Meghalaya',
  'Mizoram',
  'Nagaland',
  'Odisha',
  'Punjab',
  'Rajasthan',
  'Sikkim',
  'Tamil Nadu',
  'Telangana',
  'Tripura',
  'Uttar Pradesh',
  'Uttarakhand',
  'West Bengal',
  'Andaman and Nicobar Islands',
  'Chandigarh',
  'Dadra and Nagar Haveli and Daman and Diu',
  'Delhi',
  'Jammu and Kashmir',
  'Ladakh',
  'Lakshadweep',
  'Puducherry',
];

const _officialTenderSourcePack = <Map<String, dynamic>>[
  {
    'sourceKey': 'gem-public-bids',
    'sourceName': 'GeM · public ongoing bids',
    'startUrl': 'https://bidplus.gem.gov.in/all-bids',
    'policyUrl': 'https://gem.gov.in/terms-of-use',
    'domain': 'bidplus.gem.gov.in',
    'sourceType': 'government_tenders',
    'adapter': 'gem_public_search',
    'searchTerms': [
      'printer',
      'multifunction printer',
      'multifunction device',
      'multifunction copier',
      'photocopier',
      'photocopy machine',
      'digital copier',
      'A3 copier',
      'A3 MFP printer',
      'laser printer',
      'passbook printer',
      'dot matrix printer',
      'barcode printer',
      'printer maintenance',
      'photocopier maintenance',
      'printer repair service',
      'toner cartridge',
      'ink cartridge',
      'printer cartridge',
      'drum unit',
      'fuser unit',
      'scanner',
      'document scanner',
      'laptop',
      'notebook computer',
      'desktop computer',
      'computer workstation',
      'computer monitor',
      'server',
      'network switch',
      'router',
      'firewall',
      'wireless access point',
      'network security',
      'cybersecurity',
      'IT infrastructure',
      'IT hardware',
      'software licence',
      'software license',
      'database software',
      'computer maintenance',
      'UPS',
    ],
    'division': 'MFD + IT',
    'sector': 'Government procurement',
    'location': 'India',
    'buyerName': 'Government e-Marketplace buyer',
    'automationAvailable': true,
    'reviewNote': 'Public bid listing. GeM login, OTP, captcha, and bid submission are never automated.',
  },
  {
    'sourceKey': 'doitc-rajasthan-tenders',
    'sourceName': 'Rajasthan DoIT&C · tenders',
    'startUrl': 'https://doitc.rajasthan.gov.in/Content/Tenders.aspx',
    'policyUrl': 'https://doitc.rajasthan.gov.in/Content/Tenders.aspx',
    'domain': 'doitc.rajasthan.gov.in',
    'sourceType': 'government_tenders',
    'adapter': 'public_tender_table',
    'division': 'MFD + IT',
    'sector': 'Government procurement',
    'location': 'Rajasthan, India',
    'buyerName': 'Rajasthan DoIT&C / RISL',
    'automationAvailable': true,
    'reviewNote': 'The public tender-list path is monitored; document-storage paths disallowed by robots.txt are never fetched.',
  },
  {
    'sourceKey': 'cppp-epublishing',
    'sourceName': 'Central Public Procurement Portal · ePublishing',
    'startUrl': 'https://eprocure.gov.in/epublish/app',
    'policyUrl': 'https://eprocure.gov.in/epublish/app',
    'domain': 'eprocure.gov.in',
    'sourceType': 'government_tenders',
    'adapter': 'public_tender_table',
    'division': 'MFD + IT',
    'sector': 'Central government procurement',
    'location': 'India',
    'buyerName': 'Central Public Procurement Portal buyer',
    'automationAvailable': false,
    'reviewNote': 'Official portal link is ready. Automated listing access needs a compatible public listing/feed and access-policy review.',
  },
  {
    'sourceKey': 'rajasthan-eproc',
    'sourceName': 'Rajasthan eProcurement · statewide tender register',
    'startUrl': 'https://eproc.rajasthan.gov.in/nicgep/app?component=%24DirectLink&page=FrontEndTendersByOrganisation&service=direct',
    'policyUrl': 'https://eproc.rajasthan.gov.in/nicgep/app',
    'domain': 'eproc.rajasthan.gov.in',
    'sourceType': 'government_tenders',
    'adapter': 'public_tender_table',
    'division': 'MFD + IT',
    'sector': 'State government procurement',
    'location': 'Rajasthan, India',
    'state': 'Rajasthan',
    'buyerName': 'Rajasthan government procuring entity',
    'automationAvailable': true,
    'reviewNote': 'Public tender register, read-only. Login, CAPTCHA, and bid submission remain manual. The list provides buyer, city hints, published/closing/opening dates, tender ID, and the official detail link.',
  },
  {
    'sourceKey': 'rajasthan-shpp',
    'sourceName': 'Rajasthan SHPP · latest bids',
    'startUrl': 'https://shpp.rajasthan.gov.in/tender-table',
    'policyUrl': 'https://shpp.rajasthan.gov.in/tender-table',
    'domain': 'shpp.rajasthan.gov.in',
    'sourceType': 'government_tenders',
    'adapter': 'public_tender_table',
    'division': 'MFD + IT',
    'sector': 'State government procurement',
    'location': 'Rajasthan, India',
    'buyerName': 'Rajasthan procuring entity',
    'automationAvailable': false,
    'reviewNote': 'Official portal link is ready. It is a client-rendered page and does not publish a crawler-readable robots policy.',
  },
  {
    'sourceKey': 'nicsi-gem-bids',
    'sourceName': 'NICSI · current GeM bids',
    'startUrl': 'https://nicsi.nic.in/nicsi/nicsi-gem-bids/',
    'policyUrl': 'https://nicsi.nic.in/nicsi/nicsi-gem-bids/',
    'domain': 'nicsi.nic.in',
    'sourceType': 'government_tenders',
    'adapter': 'public_tender_table',
    'division': 'MFD + IT',
    'sector': 'GeM bids published by NICSI',
    'location': 'India',
    'buyerName': 'National Informatics Centre Services Incorporated',
    'automationAvailable': false,
    'reviewNote': 'Official current-bid page. Its robots.txt endpoint currently returns an HTML redirect, so automated access stays off.',
  },
];

final ValueNotifier<int> _buyerLeadScanRequests = ValueNotifier<int>(0);

class AdminSalesCenterPage extends StatefulWidget {
  const AdminSalesCenterPage({
    super.key,
    required this.administratorUid,
    this.onToggleTheme,
    this.isDark = false,
    this.onReturnToPortal,
  });

  final String administratorUid;
  final VoidCallback? onToggleTheme;
  final bool isDark;
  final VoidCallback? onReturnToPortal;

  @override
  State<AdminSalesCenterPage> createState() => _AdminSalesCenterPageState();
}

class _AdminSalesCenterPageState extends State<AdminSalesCenterPage>
    with SingleTickerProviderStateMixin {
  static const _destinations = <_SalesDestination>[
    _SalesDestination(
      'Marketing',
      'Reach, enquiries and growth',
      Icons.insights_rounded,
    ),
    _SalesDestination(
      'Leads',
      'Buyer opportunities and follow-ups',
      Icons.groups_2_outlined,
    ),
    _SalesDestination(
      'Tenders',
      'Public bids and deadlines',
      Icons.gavel_rounded,
    ),
    _SalesDestination(
      'Quotes',
      'Prepare and track quotations',
      Icons.request_quote_outlined,
    ),
    _SalesDestination(
      'Catalog',
      'Products, models and pricing',
      Icons.inventory_2_outlined,
    ),
    _SalesDestination(
      'Growth Agent',
      'Website search and enquiry opportunities',
      Icons.auto_awesome_rounded,
    ),
    _SalesDestination(
      'APIs',
      'Search and document connections',
      Icons.hub_outlined,
    ),
  ];

  late final TabController _tabs;
  var _selectedIndex = 0;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: _destinations.length, vsync: this);
    _tabs.addListener(() {
      if (_selectedIndex != _tabs.index && mounted) {
        setState(() {
          _selectedIndex = _tabs.index;
        });
      }
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _selectDestination(int index) {
    _tabs.animateTo(index);
  }

  @override
  Widget build(BuildContext context) {
    final selected = _destinations[_selectedIndex];
    final pages = <Widget>[
      MarketingDashboardPage(
        administratorUid: widget.administratorUid,
        onOpenGrowthAgent: () => _selectDestination(5),
      ),
      _LeadPipeline(administratorUid: widget.administratorUid),
      _TenderDesk(administratorUid: widget.administratorUid),
      AdminSalesQuotesPage(administratorUid: widget.administratorUid),
      AdminProductCatalogPage(administratorUid: widget.administratorUid),
      GrowthAgentPage(
        administratorUid: widget.administratorUid,
        onOpenLeads: () => _selectDestination(1),
        onOpenTenders: () => _selectDestination(2),
      ),
      const _SalesIntegrationsPage(),
    ];

    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      body: SafeArea(
        child: Column(
          children: [
            _SalesWorkspaceHeader(
              destination: selected,
              onToggleTheme: widget.onToggleTheme,
              isDark: widget.isDark,
              onBack: _returnToPortal,
            ),
            _SalesWorkspaceNavigation(
              selectedIndex: _selectedIndex,
              destinations: _destinations,
              onSelect: _selectDestination,
            ),
            Expanded(child: _salesPages(pages)),
          ],
        ),
      ),
    );
  }

  void _returnToPortal() {
    if (widget.onReturnToPortal != null) {
      widget.onReturnToPortal!();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  Widget _salesPages(List<Widget> pages) => TabBarView(
    controller: _tabs,
    physics: const NeverScrollableScrollPhysics(),
    children: pages,
  );
}

class _SalesWorkspaceNavigation extends StatelessWidget {
  const _SalesWorkspaceNavigation({
    required this.selectedIndex,
    required this.destinations,
    required this.onSelect,
  });

  final int selectedIndex;
  final List<_SalesDestination> destinations;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final marketingSelected = selectedIndex == 0 || selectedIndex >= 5;
    final visibleIndices = marketingSelected
        ? const [0, 5, 6]
        : const [1, 2, 3, 4];

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _SalesWorkspaceGroupTab(
                  label: 'Marketing',
                  icon: Icons.campaign_outlined,
                  selected: marketingSelected,
                  onTap: () => onSelect(0),
                ),
                const SizedBox(width: 8),
                _SalesWorkspaceGroupTab(
                  label: 'Sales',
                  icon: Icons.point_of_sale_outlined,
                  selected: !marketingSelected,
                  onTap: () => onSelect(1),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final index in visibleIndices) ...[
                  _SalesWorkspaceDestinationTab(
                    destination: destinations[index],
                    selected: index == selectedIndex,
                    onTap: () => onSelect(index),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
          const SizedBox(height: 3),
          Text(
            marketingSelected ? 'MARKETING TOOLS' : 'SALES PIPELINE',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.05,
            ),
          ),
        ],
      ),
    );
  }
}

class _SalesWorkspaceGroupTab extends StatelessWidget {
  const _SalesWorkspaceGroupTab({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected ? scheme.primary : Colors.transparent,
      borderRadius: BorderRadius.circular(13),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(13),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 18,
                color: selected ? scheme.onPrimary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: selected ? scheme.onPrimary : scheme.onSurface,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SalesWorkspaceDestinationTab extends StatelessWidget {
  const _SalesWorkspaceDestinationTab({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final _SalesDestination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected ? scheme.secondaryContainer : scheme.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? scheme.primary.withValues(alpha: 0.25)
                  : scheme.outlineVariant,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                destination.icon,
                size: 18,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 7),
              Text(
                destination.label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: selected ? scheme.primary : scheme.onSurface,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SalesDestination {
  const _SalesDestination(this.label, this.description, this.icon);

  final String label;
  final String description;
  final IconData icon;
}

class _SalesSidebar extends StatelessWidget {
  const _SalesSidebar({
    required this.selectedIndex,
    required this.destinations,
    required this.onSelect,
    required this.onReturn,
    required this.onToggleTheme,
    required this.isDark,
  });

  final int selectedIndex;
  final List<_SalesDestination> destinations;
  final ValueChanged<int> onSelect;
  final VoidCallback onReturn;
  final VoidCallback? onToggleTheme;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.surfaceContainerLow,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 21, 18, 23),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.auto_graph_rounded,
                    color: scheme.onPrimary,
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Ech El Bee',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      Text(
                        'Sales workspace',
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 16, 8),
            child: Text(
              'GROWTH',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2,
              ),
            ),
          ),
          for (var index = 0; index < destinations.length; index++)
            _SalesNavigationItem(
              destination: destinations[index],
              selected: index == selectedIndex,
              onTap: () => onSelect(index),
            ),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
            child: OutlinedButton.icon(
              onPressed: onReturn,
              icon: const Icon(Icons.arrow_back_rounded, size: 18),
              label: const Text('Return to admin portal'),
              style: OutlinedButton.styleFrom(
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(15, 5, 12, 14),
            child: Row(
              children: [
                Icon(
                  Icons.cloud_done_outlined,
                  size: 17,
                  color: scheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Workspace ready',
                    style: Theme.of(context).textTheme.labelMedium
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
                if (onToggleTheme != null)
                  IconButton(
                    tooltip: isDark
                        ? 'Switch to light mode'
                        : 'Switch to dark mode',
                    onPressed: onToggleTheme,
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      isDark
                          ? Icons.light_mode_outlined
                          : Icons.dark_mode_outlined,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SalesNavigationItem extends StatelessWidget {
  const _SalesNavigationItem({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final _SalesDestination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      child: Material(
        color: selected ? scheme.secondaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(
              children: [
                Icon(
                  destination.icon,
                  size: 21,
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        destination.label,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: selected ? scheme.primary : scheme.onSurface,
                          fontWeight: selected
                              ? FontWeight.w800
                              : FontWeight.w600,
                        ),
                      ),
                      Text(
                        destination.description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                if (selected)
                  Icon(
                    Icons.chevron_right_rounded,
                    color: scheme.primary,
                    size: 19,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SalesWorkspaceHeader extends StatelessWidget {
  const _SalesWorkspaceHeader({
    required this.destination,
    required this.onToggleTheme,
    required this.isDark,
    required this.onBack,
    this.onMenu,
  });

  final _SalesDestination destination;
  final VoidCallback? onToggleTheme;
  final bool isDark;
  final VoidCallback onBack;
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final compact = MediaQuery.sizeOf(context).width < 600;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(compact ? 5 : 22, 8, compact ? 8 : 18, 10),
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Row(
        children: [
          if (onMenu != null)
            Builder(
              builder: (context) => IconButton(
                tooltip: 'Open sales navigation',
                onPressed: onMenu,
                icon: const Icon(Icons.menu_rounded),
              ),
            )
          else
            IconButton(
              tooltip: 'Return to admin portal',
              onPressed: onBack,
              icon: const Icon(Icons.arrow_back_rounded),
            ),
          if (!compact) ...[
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: scheme.secondaryContainer,
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(destination.icon, color: scheme.primary),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  destination.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
                if (!compact)
                  Text(
                    destination.description,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          if (onToggleTheme != null)
            IconButton(
              tooltip: isDark ? 'Switch to light mode' : 'Switch to dark mode',
              onPressed: onToggleTheme,
              icon: Icon(
                isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              ),
            ),
        ],
      ),
    );
  }
}

class _SalesIntegrationsPage extends StatefulWidget {
  const _SalesIntegrationsPage();

  @override
  State<_SalesIntegrationsPage> createState() => _SalesIntegrationsPageState();
}

class _SalesIntegrationsPageState extends State<_SalesIntegrationsPage> {
  Map<String, dynamic> _apiStatus = const {};
  bool _loadingApiStatus = true;
  bool _savingApiKey = false;
  String _apiStatusError = '';

  Uri get _apiConfigUri => Uri.base.resolve('api/apish-gem-config.php');

  void _message(String value) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(value)));
    }
  }

  Future<String> _adminToken() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Sign in again as an Admin.');
    final token = await user.getIdToken();
    if (token == null || token.isEmpty) {
      throw StateError('Could not verify the current Admin session.');
    }
    return token;
  }

  Map<String, dynamic> _decodeApiReply(http.Response response) {
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw StateError(
        'The API.SH settings service returned an invalid response.',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(
        '${decoded['message'] ?? 'Could not update the API.SH connection.'}',
      );
    }
    return decoded;
  }

  Future<void> _loadApiStatus() async {
    if (mounted)
      setState(() {
        _loadingApiStatus = true;
        _apiStatusError = '';
      });
    try {
      final token = await _adminToken();
      final response = await http
          .get(
            _apiConfigUri,
            headers: {
              'Authorization': 'Bearer $token',
              'Accept': 'application/json',
            },
          )
          .timeout(const Duration(seconds: 20));
      final payload = _decodeApiReply(response);
      if (mounted)
        setState(() {
          _apiStatus = payload;
        });
    } catch (error) {
      if (mounted)
        setState(() {
          _apiStatusError = '$error';
        });
    } finally {
      if (mounted)
        setState(() {
          _loadingApiStatus = false;
        });
    }
  }

  Future<void> _configureApiKey() async {
    final controller = TextEditingController();
    final key = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Connect API.SH GeM'),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Paste your API.SH key here. It should start with ash_. The key is sent directly to this portal’s secure server and is not saved in Firebase or the browser.',
              ),
              const SizedBox(height: 14),
              TextField(
                controller: controller,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                keyboardType: TextInputType.visiblePassword,
                decoration: const InputDecoration(
                  labelText: 'API.SH key',
                  hintText: 'ash_…',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Create a dedicated API.SH key with the GeM bids-by-location endpoint enabled and a 900-credit monthly cap.',
                style: Theme.of(dialogContext).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Save securely'),
          ),
        ],
      ),
    );
    final value = key?.trim() ?? '';
    controller.clear();
    controller.dispose();
    if (value.isEmpty) return;
    setState(() {
      _savingApiKey = true;
      _apiStatusError = '';
    });
    try {
      final token = await _adminToken();
      final response = await http
          .post(
            _apiConfigUri,
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({'apiKey': value}),
          )
          .timeout(const Duration(seconds: 25));
      _decodeApiReply(response);
      await _loadApiStatus();
      if (mounted)
        _message(
          'API.SH GeM key saved securely. Open Tenders and select Scan now to fetch Rajasthan bids.',
        );
    } catch (error) {
      if (mounted) {
        setState(() {
          _apiStatusError = '$error';
        });
        _message('Could not save the API.SH key: $error');
      }
    } finally {
      if (mounted)
        setState(() {
          _savingApiKey = false;
        });
    }
  }

  Future<void> _removeApiKey() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove API.SH connection?'),
        content: const Text(
          'This removes the API key from the portal server. The public GeM scan remains available as a fallback.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep key'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Remove key'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _savingApiKey = true;
      _apiStatusError = '';
    });
    try {
      final token = await _adminToken();
      final response = await http
          .delete(
            _apiConfigUri,
            headers: {
              'Authorization': 'Bearer $token',
              'Accept': 'application/json',
            },
          )
          .timeout(const Duration(seconds: 20));
      _decodeApiReply(response);
      await _loadApiStatus();
      if (mounted) _message('API.SH GeM key removed.');
    } catch (error) {
      if (mounted) {
        setState(() {
          _apiStatusError = '$error';
        });
        _message('Could not remove the API.SH key: $error');
      }
    } finally {
      if (mounted)
        setState(() {
          _savingApiKey = false;
        });
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadApiStatus());
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    final cardWidth = width >= 1180
        ? (width - 64) / 3
        : width >= 760
        ? (width - 48) / 2
        : width - 32;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [scheme.primaryContainer, scheme.surfaceContainerHighest],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Row(
            children: [
              Icon(Icons.hub_outlined, color: scheme.primary, size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Search connections & APIs',
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'See what currently feeds the portal and compare optional web-search providers before connecting a paid key.',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _integrationSectionTitle(
          context,
          'Connected in this portal',
          'Current data and tender paths',
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _IntegrationCard(
              width: cardWidth,
              title: 'Firebase Authentication + Firestore',
              status: 'CONNECTED',
              detail: 'Employee/Admin sign-in, live portal records, tender and lead storage, and scan history.',
              url: 'https://console.firebase.google.com/project/ech-el-bee-fsm',
              icon: Icons.cloud_done_outlined,
            ),
            _IntegrationCard(
              width: cardWidth,
              title: 'MilesWeb discovery endpoint',
              status: 'CONNECTED',
              detail: 'The portal calls its hosted PHP discovery service for approved public-source scans. No paid web-search key is configured.',
              url: 'https://echelbee.in/fsm-portal/api/lead-discovery.php',
              icon: Icons.dns_outlined,
            ),
            _IntegrationCard(
              width: cardWidth,
              title: 'GeM public bids',
              status: 'PUBLIC SEARCH',
              detail: 'Public ongoing MFD/IT bids are checked with rotating product searches. GeM account sign-in, OTP, CAPTCHA, and bid submission stay manual.',
              url: 'https://bidplus.gem.gov.in/all-bids',
              icon: Icons.gavel_outlined,
            ),
            _IntegrationCard(
              width: cardWidth,
              title: 'Rajasthan eProcurement',
              status: 'PUBLIC REGISTER',
              detail: 'The official Rajasthan tender register is scanned for live MFD/IT notices. Jaipur is ranked first, followed by other Rajasthan districts.',
              url: 'https://eproc.rajasthan.gov.in/nicgep/app?component=%24DirectLink&page=FrontEndTendersByOrganisation&service=direct',
              icon: Icons.account_balance_outlined,
            ),
            _IntegrationCard(
              width: cardWidth,
              title: 'Rajasthan DoIT&C tenders',
              status: 'SOURCE CATALOG',
              detail: 'Official department tender page. Automated checks depend on the source being enabled and its public listing remaining accessible.',
              url: 'https://doitc.rajasthan.gov.in/Content/Tenders.aspx',
              icon: Icons.account_balance_outlined,
            ),
            _IntegrationCard(
              width: cardWidth,
              title: 'Central Public Procurement Portal',
              status: 'OFFICIAL LINK · MANUAL REVIEW',
              detail: 'Official ePublishing portal. A compatible public feed is not currently connected to the scanner.',
              url: 'https://eprocure.gov.in/epublish/app',
              icon: Icons.policy_outlined,
            ),
            _IntegrationCard(
              width: cardWidth,
              title: 'Rajasthan SHPP',
              status: 'OFFICIAL LINK · MANUAL REVIEW',
              detail: 'Official Rajasthan public procurement portal. Its current listing is client-rendered and is not automatically scanned.',
              url: 'https://shpp.rajasthan.gov.in/tender-table',
              icon: Icons.account_balance_outlined,
            ),
            _IntegrationCard(
              width: cardWidth,
              title: 'NICSI current GeM bids',
              status: 'OFFICIAL LINK · MANUAL REVIEW',
              detail: 'Official NICSI bid page. Automated access is off because the listing access policy is not currently verified.',
              url: 'https://nicsi.nic.in/nicsi/nicsi-gem-bids/',
              icon: Icons.policy_outlined,
            ),
            _IntegrationCard(
              width: cardWidth,
              title: 'Google Drive documents',
              status: 'LINKS ONLY',
              detail: 'Drive/Docs links can be saved on leads and tenders. Direct Drive API upload and background sync are not configured.',
              url: 'https://drive.google.com/',
              icon: Icons.folder_open_outlined,
            ),
          ],
        ),
        const SizedBox(height: 18),
        _integrationSectionTitle(
          context,
          'API.SH GeM tender search',
          'Rajasthan and Jaipur · public bids · server-side key storage',
        ),
        const SizedBox(height: 8),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.gavel_rounded, color: scheme.primary, size: 26),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'GeM bids by delivery location',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          Text(
                            _loadingApiStatus
                                ? 'Checking secure connection…'
                                : (_apiStatus['configured'] == true
                                      ? 'Connected · ${_apiStatus['monthlyCalls'] ?? 0}/${_apiStatus['monthlyCap'] ?? 900} portal calls this month'
                                      : 'Not connected · add your API.SH key to enable provider-backed GeM search'),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    if (_loadingApiStatus || _savingApiKey)
                      const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      Icon(
                        _apiStatus['configured'] == true
                            ? Icons.verified_rounded
                            : Icons.key_outlined,
                        color: _apiStatus['configured'] == true
                            ? Colors.green
                            : scheme.onSurfaceVariant,
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  'Scans alternate Jaipur and Rajasthan, keep only open MFD/plotter and IT tenders with a valid deadline, and save GeM document links. API.SH allows 1,000 free credits monthly; this portal stops after 900 calls and makes at most one API call per hour. The existing public GeM scan remains as the fallback.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (_apiStatusError.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(_apiStatusError, style: TextStyle(color: scheme.error)),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _savingApiKey ? null : _configureApiKey,
                      icon: Icon(
                        _apiStatus['configured'] == true
                            ? Icons.key_rounded
                            : Icons.add_link_rounded,
                      ),
                      label: Text(
                        _apiStatus['configured'] == true
                            ? 'Replace API key'
                            : 'Configure API.SH',
                      ),
                    ),
                    if (_apiStatus['configured'] == true)
                      OutlinedButton.icon(
                        onPressed: _savingApiKey ? null : _removeApiKey,
                        icon: const Icon(Icons.link_off_rounded),
                        label: const Text('Disconnect'),
                      ),
                    OutlinedButton.icon(
                      onPressed: _loadingApiStatus ? null : _loadApiStatus,
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Refresh status'),
                    ),
                    TextButton.icon(
                      onPressed: () => _openWebLink(
                        'https://api.sh/docs/gem-bids-by-location',
                      ),
                      icon: const Icon(Icons.open_in_new_rounded),
                      label: const Text('API documentation'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        _integrationSectionTitle(
          context,
          'Optional search APIs',
          'Published plans checked 27 November 2026',
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _IntegrationCard(
              width: cardWidth,
              title: 'Tavily Search API',
              status: 'FREE STARTER · NOT CONNECTED',
              detail: 'Published free plan: 1,000 API credits/month, no card. Pay-as-you-go is listed at US\$0.008 per credit. Search, extract, and crawl can use different credit amounts.',
              url: 'https://www.tavily.com/pricing',
              icon: Icons.travel_explore_outlined,
            ),
            _IntegrationCard(
              width: cardWidth,
              title: 'Brave Search API',
              status: 'LOW-COST OPTION · NOT CONNECTED',
              detail: 'Published Search plan: US\$5 per 1,000 requests and US\$5 monthly credits. Useful for broad web discovery; a server-side key is required.',
              url: 'https://api-dashboard.search.brave.com/documentation/pricing',
              icon: Icons.search_rounded,
            ),
            _IntegrationCard(
              width: cardWidth,
              title: 'SerpApi',
              status: 'FREE TRIAL TIER · NOT CONNECTED',
              detail: 'Published free plan: 250 searches/month. The listed Starter plan is US\$25/month for 1,000 searches.',
              url: 'https://serpapi.com/pricing',
              icon: Icons.query_stats_rounded,
            ),
            _IntegrationCard(
              width: cardWidth,
              title: 'Google Custom Search JSON API',
              status: 'NOT RECOMMENDED FOR NEW SETUP',
              detail: 'Google says this API is closed to new customers; existing customers must transition by 1 January 2027. Don’t build a new integration around it.',
              url: 'https://developers.google.com/custom-search/v1/overview',
              icon: Icons.info_outline_rounded,
            ),
          ],
        ),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.tips_and_updates_outlined, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Coverage note: no search engine can guarantee that every public lead or tender is found. Current automatic discovery is limited to the approved sources above and runs while the portal is open. A general-web provider would need a server-side API key and usage limits before its results could be saved here. Prices and free quotas can change; open a provider card to verify its current terms.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

Widget _integrationSectionTitle(
  BuildContext context,
  String title,
  String subtitle,
) => Padding(
  padding: const EdgeInsets.only(left: 2),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: Theme.of(context).textTheme.titleMedium
            ?.copyWith(fontWeight: FontWeight.w800),
      ),
      Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
    ],
  ),
);

class _IntegrationCard extends StatelessWidget {
  const _IntegrationCard({
    required this.width,
    required this.title,
    required this.status,
    required this.detail,
    required this.url,
    required this.icon,
  });

  final double width;
  final String title;
  final String status;
  final String detail;
  final String url;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: Card(
        margin: EdgeInsets.zero,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => _openWebLink(url),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(icon, color: scheme.primary),
                    ),
                    const Spacer(),
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.secondaryContainer,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          status,
                          textAlign: TextAlign.end,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: scheme.onSecondaryContainer,
                                fontWeight: FontWeight.w800,
                              ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 11),
                Text(
                  title,
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 5),
                Text(
                  detail,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(height: 1.35, color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: scheme.primary,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.open_in_new_rounded,
                      size: 17,
                      color: scheme.primary,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class AdminSalesSummary extends StatefulWidget {
  const AdminSalesSummary({super.key, required this.onOpen});

  final VoidCallback onOpen;

  @override
  State<AdminSalesSummary> createState() => _AdminSalesSummaryState();
}

class _AdminSalesSummaryState extends State<AdminSalesSummary> {
  late Future<(int, int, int)> _counts;

  @override
  void initState() {
    super.initState();
    _counts = _loadCounts();
  }

  Future<(int, int, int)> _loadCounts() async {
    final db = FirebaseFirestore.instance;
    final results = await Future.wait([
      db
          .collection('salesLeads')
          .where('isDeleted', isEqualTo: false)
          .count()
          .get(),
      db
          .collection('salesTenders')
          .where('isDeleted', isEqualTo: false)
          .count()
          .get(),
      db
          .collection('salesQuotations')
          .where('isDeleted', isEqualTo: false)
          .count()
          .get(),
    ]);
    return (
      results[0].count ?? 0,
      results[1].count ?? 0,
      results[2].count ?? 0,
    );
  }

  void _refresh() => setState(() {
    _counts = _loadCounts();
  });

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.trending_up_rounded,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Sales and opportunities',
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      'MFD · IT · government tenders',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: _refresh,
                tooltip: 'Refresh sales totals',
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FutureBuilder<(int, int, int)>(
            future: _counts,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Text(
                  'Sales totals will appear after the Phase 3 Firestore rules are published.',
                );
              }
              if (!snapshot.hasData) return const LinearProgressIndicator();
              return Row(
                children: [
                  Expanded(
                    child: _SalesMetric(
                      label: 'Active leads',
                      value: '${snapshot.data!.$1}',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SalesMetric(
                      label: 'Tracked tenders',
                      value: '${snapshot.data!.$2}',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SalesMetric(
                      label: 'Draft quotes',
                      value: '${snapshot.data!.$3}',
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonalIcon(
              onPressed: widget.onOpen,
              icon: const Icon(Icons.arrow_forward_rounded),
              label: const Text('Open sales center'),
            ),
          ),
        ],
      ),
    ),
  );
}

class _LeadPipeline extends StatefulWidget {
  const _LeadPipeline({required this.administratorUid});

  final String administratorUid;

  @override
  State<_LeadPipeline> createState() => _LeadPipelineState();
}

class _LeadPipelineState extends State<_LeadPipeline> {
  final _search = TextEditingController();
  String _division = 'All';
  String _stage = 'All';
  String _location = 'All';
  String _state = 'Rajasthan';
  String _city = 'All';
  String _deadlineFilter = 'All';
  bool _overdueOnly = false;
  bool _metricSelected = false;
  bool _busy = false;

  void _showLeadMetric(String metric) {
    setState(() {
      _search.clear();
      _division = metric == 'MFD' || metric == 'IT' ? metric : 'All';
      _stage = 'All';
      _location = 'All';
      _state = 'All';
      _city = 'All';
      _deadlineFilter = 'All';
      _overdueOnly = metric == 'Overdue';
      _metricSelected = true;
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Query<Map<String, dynamic>> get _query => FirebaseFirestore.instance
      .collection('salesLeads')
      .where('isDeleted', isEqualTo: false)
      .orderBy('updatedAt', descending: true);

  void _message(String value) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(value)));
    }
  }

  Future<void> _editLead({
    DocumentSnapshot<Map<String, dynamic>>? document,
  }) async {
    final initial = document?.data() ?? const <String, dynamic>{};
    final values = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _LeadEditor(initial: initial),
    );
    if (values == null) return;
    setState(() {
      _busy = true;
    });
    try {
      final db = FirebaseFirestore.instance;
      final ref = document == null
          ? db.collection('salesLeads').doc()
          : db.collection('salesLeads').doc(document.id);
      final batch = db.batch();
      batch.set(ref, {
        ...values,
        'isDeleted': false,
        'updatedByUid': widget.administratorUid,
        'updatedAt': FieldValue.serverTimestamp(),
        if (document == null) ...{
          'createdByUid': widget.administratorUid,
          'createdAt': FieldValue.serverTimestamp(),
          'convertedCustomerId': null,
        },
      }, SetOptions(merge: true));
      batch.set(db.collection('salesLeadEvents').doc(), {
        'leadId': ref.id,
        'eventType': document == null ? 'created' : 'updated',
        'fromStage': document?.data()?['stage'] ?? '',
        'toStage': values['stage'] ?? initial['stage'] ?? 'New',
        'actorUid': widget.administratorUid,
        'details': document == null
            ? 'Lead record created.'
            : 'Lead record details updated.',
        'createdAt': FieldValue.serverTimestamp(),
      });
      await batch.commit();
      _message(document == null ? 'Lead saved.' : 'Lead updated.');
    } on FirebaseException catch (error) {
      _message('Could not save the lead: ${error.message ?? error.code}');
    } catch (error) {
      _message('Could not save the lead: $error');
    } finally {
      if (mounted)
        setState(() {
          _busy = false;
        });
    }
  }

  Future<void> _manageLeadSources() async {
    await showDialog<void>(
      context: context,
      builder: (_) =>
          _LeadSourceManagerDialog(administratorUid: widget.administratorUid),
    );
  }

  Future<void> _runLeadDiscovery() async {
    _buyerLeadScanRequests.value++;
    DefaultTabController.maybeOf(context)?.animateTo(1);
    _message(
      'Scanning official MFD and IT procurement notices for buyer leads.',
    );
  }

  Future<void> _moveToTrash(DocumentSnapshot<Map<String, dynamic>> doc) async {
    final data = doc.data() ?? const <String, dynamic>{};
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Move this lead to Trash?'),
        content: const Text(
          'It can be restored for 60 days. After that, the next Admin cleanup permanently deletes it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Move to Trash'),
          ),
        ],
      ),
    );
    if (accepted != true) return;
    try {
      await TrashArchiveService.moveToTrash(
        sourceCollection: 'salesLeads',
        sourceId: doc.id,
        itemType: 'Sales lead',
        displayName: '${data['organizationName'] ?? 'Lead'}',
        displayDetails:
            '${data['division'] ?? ''} · ${data['sector'] ?? ''} · ${data['location'] ?? ''}',
        administratorUid: widget.administratorUid,
      );
      _message('Lead moved to Trash.');
    } catch (error) {
      _message('Could not move the lead to Trash: $error');
    }
  }

  Future<void> _convertToCustomer(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) async {
    final data = doc.data() ?? const <String, dynamic>{};
    if (data['stage'] != 'Won') {
      _message('Move the opportunity to Won before converting it.');
      return;
    }
    final prior = '${data['convertedCustomerId'] ?? ''}'.trim();
    if (prior.isNotEmpty) {
      _message('This lead is already linked to customer $prior.');
      return;
    }
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Convert to customer?'),
        content: Text(
          'The customer directory will check for a matching organization/contact before creating a new customer record for ${data['organizationName'] ?? 'this lead'}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Convert'),
          ),
        ],
      ),
    );
    if (accepted != true) return;
    try {
      final customerId = await upsertCustomerRecord(
        database: FirebaseFirestore.instance,
        administratorUid: widget.administratorUid,
        customer: {
          'name': data['organizationName'] ?? '',
          'contactPerson': data['contactPerson'] ?? '',
          'phone': data['businessPhone'] ?? '',
          'email': data['businessEmail'] ?? '',
          'siteAddress': data['businessAddress'] ?? '',
          'city': data['location'] ?? '',
          'notes':
              'Converted from Phase 3 lead ${doc.id}. ${data['notes'] ?? ''}',
        },
      );
      final batch = FirebaseFirestore.instance.batch();
      batch.update(doc.reference, {
        'convertedCustomerId': customerId,
        'convertedAt': FieldValue.serverTimestamp(),
        'updatedByUid': widget.administratorUid,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      batch.set(
        FirebaseFirestore.instance.collection('salesLeadEvents').doc(),
        {
          'leadId': doc.id,
          'eventType': 'converted_to_customer',
          'fromStage': 'Won',
          'toStage': 'Won',
          'actorUid': widget.administratorUid,
          'details': 'Linked to customer record $customerId.',
          'createdAt': FieldValue.serverTimestamp(),
        },
      );
      await batch.commit();
      _message('Lead linked to the customer directory.');
    } catch (error) {
      _message('Could not convert this lead: $error');
    }
  }

  Future<void> _exportToSheets(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
  ) async {
    try {
      final workbook = Excel.createExcel();
      workbook.rename('Sheet1', 'Leads');
      final sheet = workbook['Leads'];
      final headers = [
        'organizationName',
        'division',
        'sector',
        'location',
        'website',
        'businessAddress',
        'contactPerson',
        'businessEmail',
        'businessPhone',
        'sourceName',
        'sourceUrl',
        'productsPitched',
        'stage',
        'fitReason',
        'nextAction',
        'followUpDate',
        'driveFolderUrl',
        'emailMarketingAllowed',
        'whatsappMarketingAllowed',
        'permissionEvidence',
        'notes',
      ];
      sheet.appendRow(headers.map(TextCellValue.new).toList());
      for (final doc in docs) {
        final data = doc.data();
        sheet.appendRow(
          headers.map((header) {
            final value = data[header];
            if (header == 'followUpDate' && value is Timestamp) {
              return TextCellValue(_dateKey(value.toDate()));
            }
            return TextCellValue(
              value is List ? value.join(', ') : '${value ?? ''}',
            );
          }).toList(),
        );
      }
      final encoded = workbook.encode();
      if (encoded == null) throw StateError('Could not create the workbook.');
      await FileSaver.instance.saveToDownloads(
        name: 'echelbee_sales_leads_${_dateKey(DateTime.now())}',
        bytes: Uint8List.fromList(encoded),
        fileExtension: 'xlsx',
        mimeType: MimeType.custom,
        customMimeType:
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        subfolder: 'EchElBeeFSM',
      );
      _message('Lead spreadsheet saved. You can upload it to Google Drive.');
    } catch (error) {
      _message('Could not export leads: $error');
    }
  }

  Future<void> _importFromSheets() async {
    var committedCount = 0;
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['xlsx'],
      );
      if (files.isEmpty) return;
      final file = files.single;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) throw StateError('The selected spreadsheet is empty.');
      if (bytes.length > 20 * 1024 * 1024) {
        throw StateError('Choose a spreadsheet smaller than 20 MB.');
      }
      final workbook = Excel.decodeBytes(bytes);
      final populatedSheets = workbook.tables.values
          .where((sheet) => sheet.rows.isNotEmpty)
          .toList();
      final table = populatedSheets.isEmpty ? null : populatedSheets.first;
      if (table == null) throw StateError('No spreadsheet rows were found.');
      final rows = table.rows
          .map(
            (row) => row.map((cell) => '${cell?.value ?? ''}'.trim()).toList(),
          )
          .toList();
      final headers = rows.first.map(_header).toList();
      int indexOf(String field) => headers.indexOf(field);
      final organizationColumn = indexOf('organizationname');
      final divisionColumn = indexOf('division');
      if (organizationColumn < 0 || divisionColumn < 0) {
        throw StateError(
          'The first row must include organizationName and division headers. Export a template from this page to see the supported columns.',
        );
      }
      final existing = await FirebaseFirestore.instance
          .collection('salesLeads')
          .where('isDeleted', isEqualTo: false)
          .get();
      final known = existing.docs.map((doc) => _leadKey(doc.data())).toSet();
      final candidates = <Map<String, String>>[];
      var skipped = 0;
      for (final row in rows.skip(1)) {
        String value(String key) {
          final column = indexOf(key);
          return column < 0 || column >= row.length ? '' : row[column];
        }

        final organization = value('organizationname');
        final division = value('division').toUpperCase();
        if (organization.isEmpty || !{'MFD', 'IT'}.contains(division)) {
          skipped++;
          continue;
        }
        final lead = <String, String>{
          for (final field in const [
            'organizationName',
            'division',
            'sector',
            'location',
            'website',
            'businessAddress',
            'contactPerson',
            'businessEmail',
            'businessPhone',
            'sourceName',
            'sourceUrl',
            'productsPitched',
            'fitReason',
            'nextAction',
            'followUpDate',
            'driveFolderUrl',
            'notes',
          ])
            field: value(_header(field)),
          'division': division,
        };
        final key = _leadKey(lead);
        if (!known.add(key)) {
          skipped++;
          continue;
        }
        candidates.add(lead);
      }
      if (candidates.isEmpty) {
        _message('No new valid leads found. $skipped rows were skipped.');
        return;
      }
      if (!mounted) return;
      final approved = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Import spreadsheet leads?'),
          content: Text(
            '${candidates.length} new leads are ready. $skipped invalid or duplicate rows will be skipped. The source file will not be changed. Marketing permissions are never enabled from an import; verify permission inside each lead record.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Import leads'),
            ),
          ],
        ),
      );
      if (approved != true) return;
      setState(() {
        _busy = true;
      });
      final db = FirebaseFirestore.instance;
      for (var offset = 0; offset < candidates.length; offset += 200) {
        final batch = db.batch();
        final portion = candidates.skip(offset).take(200).toList();
        for (final row in portion) {
          final ref = db.collection('salesLeads').doc();
          final followUp = DateTime.tryParse(row['followUpDate'] ?? '');
          batch.set(ref, {
            ...row,
            'stage': 'New',
            'emailMarketingAllowed': false,
            'whatsappMarketingAllowed': false,
            'permissionEvidence': '',
            'isDeleted': false,
            'createdByUid': widget.administratorUid,
            'updatedByUid': widget.administratorUid,
            'createdAt': FieldValue.serverTimestamp(),
            'updatedAt': FieldValue.serverTimestamp(),
            'followUpAt': followUp == null
                ? null
                : Timestamp.fromDate(followUp),
          });
          batch.set(db.collection('salesLeadEvents').doc(), {
            'leadId': ref.id,
            'eventType': 'imported',
            'fromStage': '',
            'toStage': 'New',
            'actorUid': widget.administratorUid,
            'details': 'Imported from ${file.name}.',
            'createdAt': FieldValue.serverTimestamp(),
          });
        }
        await batch.commit();
        committedCount += portion.length;
      }
      _message('${candidates.length} leads imported. $skipped rows skipped.');
    } catch (error) {
      _message(
        committedCount == 0
            ? 'Could not import the spreadsheet: $error'
            : '$committedCount leads were saved before the import stopped. The rest were not confirmed: $error',
      );
    } finally {
      if (mounted)
        setState(() {
          _busy = false;
        });
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: _query.snapshots(),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return _SalesUnavailable(
          message: 'Lead records could not be loaded. Check your connection and Admin access, then refresh.',
        );
      }
      final all = snapshot.data?.docs ?? const [];
      final active = all
          .where((doc) => doc.data()['isDeleted'] != true)
          .toList();
      final records = active.map((doc) => doc.data()).toList();
      final locations = _locationValues(records);
      final states = _stateValues(records);
      final cities = _cityValues(records, state: _state);
      final search = _search.text.trim().toLowerCase();
      final visible = active.where((doc) {
        final data = doc.data();
        final matchesDivision =
            _division == 'All' || data['division'] == _division;
        final matchesStage = _stage == 'All' || data['stage'] == _stage;
        final fields = [
          data['organizationName'],
          data['sector'],
          data['location'],
          data['contactPerson'],
          data['businessEmail'],
          data['businessPhone'],
          data['sourceName'],
          data['state'],
          data['city'],
          data['linkedTenderNumber'],
          data['fitReason'],
          data['productsPitched'],
          data['sourceUrl'],
        ];
        return matchesDivision &&
            matchesStage &&
            (!_overdueOnly ||
                (_asDate(data['followUpAt'])?.isBefore(DateTime.now()) ??
                    false)) &&
            _matchesLocationFilters(
              data,
              location: _location,
              state: _state,
              city: _city,
            ) &&
            _matchesDeadline(data['deadlineAt'], _deadlineFilter) &&
            _matchesSearch(fields, search);
      }).toList()..sort(_compareDiscoveryPriority);
      final mfd = active.where((doc) => doc.data()['division'] == 'MFD').length;
      final it = active.where((doc) => doc.data()['division'] == 'IT').length;
      final followUps = active.where((doc) {
        final date = _asDate(doc.data()['followUpAt']);
        return date != null && date.isBefore(DateTime.now());
      }).length;
      return Column(
        children: [
          SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final columns = constraints.maxWidth >= 1060
                        ? 4
                        : constraints.maxWidth >= 540
                        ? 2
                        : 1;
                    final spacing = 10.0;
                    final cardWidth =
                        (constraints.maxWidth - spacing * (columns - 1)) /
                        columns;
                    return Wrap(
                      spacing: spacing,
                      runSpacing: spacing,
                      children: [
                        SizedBox(
                          width: cardWidth,
                          child: _SalesMetric(
                            label: 'Total opportunities',
                            value: '${active.length}',
                            icon: Icons.stacked_line_chart_rounded,
                            selected:
                                _metricSelected &&
                                !_overdueOnly &&
                                _division == 'All',
                            onTap: () => _showLeadMetric('All'),
                          ),
                        ),
                        SizedBox(
                          width: cardWidth,
                          child: _SalesMetric(
                            label: 'MFD pipeline',
                            value: '$mfd',
                            icon: Icons.print_outlined,
                            selected:
                                _metricSelected &&
                                !_overdueOnly &&
                                _division == 'MFD',
                            onTap: () => _showLeadMetric('MFD'),
                          ),
                        ),
                        SizedBox(
                          width: cardWidth,
                          child: _SalesMetric(
                            label: 'IT pipeline',
                            value: '$it',
                            icon: Icons.devices_other_outlined,
                            selected:
                                _metricSelected &&
                                !_overdueOnly &&
                                _division == 'IT',
                            onTap: () => _showLeadMetric('IT'),
                          ),
                        ),
                        SizedBox(
                          width: cardWidth,
                          child: _SalesMetric(
                            label: 'Follow-ups overdue',
                            value: '$followUps',
                            icon: Icons.event_busy_outlined,
                            highlight: followUps > 0,
                            selected: _overdueOnly,
                            onTap: () => _showLeadMetric('Overdue'),
                          ),
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 8),
                _LeadDiscoveryCard(
                  onRun: _runLeadDiscovery,
                  onManageSources: _manageLeadSources,
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface,
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outline,
                    ),
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final searchWidth = constraints.maxWidth >= 1280
                          ? 310.0
                          : constraints.maxWidth >= 900
                          ? 250.0
                          : constraints.maxWidth;
                      return Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          SizedBox(
                            width: searchWidth,
                            height: 42,
                            child: TextField(
                              controller: _search,
                              onChanged: (_) => setState(() {}),
                              decoration: const InputDecoration(
                                isDense: true,
                                prefixIcon: Icon(Icons.search_rounded),
                                hintText: 'Search leads',
                              ),
                            ),
                          ),
                          _filterMenu(
                            'Division',
                            _division,
                            const ['All', 'MFD', 'IT'],
                            (value) => setState(() {
                              _division = value;
                            }),
                          ),
                          _filterMenu(
                            'Stage',
                            _stage,
                            ['All', ..._leadStages],
                            (value) => setState(() {
                              _stage = value;
                            }),
                          ),
                          _locationDropdown(
                            context: context,
                            label: 'Location',
                            value: _location,
                            options: locations,
                            onChanged: (value) => setState(() {
                              _location = value;
                            }),
                          ),
                          _locationDropdown(
                            context: context,
                            label: 'State',
                            value: _state,
                            options: states,
                            onChanged: (value) => setState(() {
                              _state = value;
                              _city = 'All';
                            }),
                          ),
                          _locationDropdown(
                            context: context,
                            label: 'City',
                            value: _city,
                            options: cities,
                            onChanged: (value) => setState(() {
                              _city = value;
                            }),
                          ),
                          _rajasthanFocusChip(),
                          _filterMenu(
                            'Deadline',
                            _deadlineFilter,
                            const [
                              'All',
                              'Next 7 days',
                              'Next 30 days',
                              'Expired',
                              'No deadline',
                            ],
                            (value) => setState(() {
                              _deadlineFilter = value;
                            }),
                          ),
                          PopupMenuButton<String>(
                            tooltip: 'More lead actions',
                            icon: const Icon(Icons.more_horiz_rounded),
                            onSelected: (value) {
                              if (value == 'import') _importFromSheets();
                              if (value == 'export') _exportToSheets(active);
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                value: 'import',
                                child: ListTile(
                                  leading: Icon(Icons.upload_file_outlined),
                                  title: Text('Import spreadsheet'),
                                  contentPadding: EdgeInsets.zero,
                                ),
                              ),
                              PopupMenuItem(
                                value: 'export',
                                child: ListTile(
                                  leading: Icon(Icons.download_outlined),
                                  title: Text('Export spreadsheet'),
                                  contentPadding: EdgeInsets.zero,
                                ),
                              ),
                            ],
                          ),
                          FilledButton.icon(
                            onPressed: _busy ? null : () => _editLead(),
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('Add lead'),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          if (_busy) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: snapshot.connectionState == ConnectionState.waiting
                ? const Center(child: CircularProgressIndicator())
                : visible.isEmpty
                ? const _SalesEmpty(
                    icon: Icons.groups_outlined,
                    title: 'No leads match this view',
                    detail: 'Use Find buyer leads to scan reviewed public GeM, Rajasthan eProcurement, and DoIT&C notices for MFD and IT purchase demand.',
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                    itemCount: visible.length,
                    itemBuilder: (context, index) {
                      final doc = visible[index];
                      return _LeadCard(
                        document: doc,
                        onOpen: () => _showLead(doc),
                        onEdit: () => _editLead(document: doc),
                        onTrash: () => _moveToTrash(doc),
                      );
                    },
                  ),
          ),
        ],
      );
    },
  );

  Future<void> _showLead(DocumentSnapshot<Map<String, dynamic>> doc) async {
    final data = doc.data() ?? const <String, dynamic>{};
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('${data['organizationName'] ?? 'Lead'}'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _DetailLine('Division', '${data['division'] ?? '—'}'),
                _DetailLine('Sector', '${data['sector'] ?? '—'}'),
                _DetailLine('Location', _displayRecordLocation(data)),
                _DetailLine('State', '${data['state'] ?? '—'}'),
                _DetailLine('City', '${data['city'] ?? '—'}'),
                _DetailLine('Bid deadline', _formattedTime(data['deadlineAt'])),
                _DetailLine('Stage', '${data['stage'] ?? 'New'}'),
                _DetailLine(
                  'Lead type',
                  '${data['leadKind'] ?? 'Manual lead'}',
                ),
                _DetailLine(
                  'Linked bid number',
                  '${data['linkedTenderNumber'] ?? '—'}',
                ),
                _DetailLine('Contact', '${data['contactPerson'] ?? '—'}'),
                _DetailLine(
                  'Business email',
                  '${data['businessEmail'] ?? '—'}',
                ),
                _DetailLine(
                  'Business phone',
                  '${data['businessPhone'] ?? '—'}',
                ),
                _DetailLine('Source', '${data['sourceName'] ?? '—'}'),
                _DetailLine('Purchase signal', '${data['fitReason'] ?? '—'}'),
                _DetailLine(
                  'Products pitched',
                  '${data['productsPitched'] ?? '—'}',
                ),
                _DetailLine('Next action', '${data['nextAction'] ?? '—'}'),
                _DetailLine('Notes', '${data['notes'] ?? '—'}'),
                if ('${data['sourceUrl'] ?? ''}'.trim().startsWith('https://'))
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => _openWebLink('${data['sourceUrl']}'),
                      icon: const Icon(Icons.open_in_new),
                      label: const Text('Open official purchase notice'),
                    ),
                  ),
                if ('${data['applicationUrl'] ?? ''}'.trim().startsWith(
                      'https://',
                    ) &&
                    data['applicationUrl'] != data['sourceUrl'])
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () =>
                          _openWebLink('${data['applicationUrl']}'),
                      icon: const Icon(Icons.open_in_new),
                      label: const Text('Open application page'),
                    ),
                  ),
                _DetailLine(
                  'Email marketing permission',
                  data['emailMarketingAllowed'] == true
                      ? 'Recorded'
                      : 'Not recorded',
                ),
                _DetailLine(
                  'WhatsApp marketing permission',
                  data['whatsappMarketingAllowed'] == true
                      ? 'Recorded'
                      : 'Not recorded',
                ),
                if ('${data['driveFolderUrl'] ?? ''}'.trim().isNotEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => _openDrive('${data['driveFolderUrl']}'),
                      icon: const Icon(Icons.folder_open_outlined),
                      label: const Text('Open Google Drive documents'),
                    ),
                  ),
                if (data['stage'] == 'Won' &&
                    '${data['convertedCustomerId'] ?? ''}'.isEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.tonalIcon(
                      onPressed: () async {
                        Navigator.pop(dialogContext);
                        await _convertToCustomer(doc);
                      },
                      icon: const Icon(Icons.person_add_alt_1_outlined),
                      label: const Text('Convert to customer'),
                    ),
                  ),
                if ('${data['convertedCustomerId'] ?? ''}'.isNotEmpty)
                  _DetailLine(
                    'Customer record',
                    '${data['convertedCustomerId']}',
                  ),
                const SizedBox(height: 10),
                Text(
                  'Activity',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                SizedBox(
                  height: 150,
                  child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: FirebaseFirestore.instance
                        .collection('salesLeadEvents')
                        .where('leadId', isEqualTo: doc.id)
                        .orderBy('createdAt', descending: true)
                        .limit(20)
                        .snapshots(),
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return const Text('Activity history is unavailable.');
                      }
                      final events = snapshot.data?.docs ?? const [];
                      if (events.isEmpty) return const Text('No activity yet.');
                      return ListView(
                        children: events.map((event) {
                          final item = event.data();
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              '${item['details'] ?? item['eventType'] ?? 'Updated'}',
                            ),
                            subtitle: Text(_formattedTime(item['createdAt'])),
                          );
                        }).toList(),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
          TextButton.icon(
            onPressed: () {
              Navigator.pop(dialogContext);
              _moveToTrash(doc);
            },
            icon: const Icon(Icons.delete_outline),
            label: const Text('Trash'),
          ),
          FilledButton.icon(
            onPressed: () {
              Navigator.pop(dialogContext);
              _editLead(document: doc);
            },
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Edit'),
          ),
        ],
      ),
    );
  }
}

class _TenderDesk extends StatefulWidget {
  const _TenderDesk({required this.administratorUid});

  final String administratorUid;

  @override
  State<_TenderDesk> createState() => _TenderDeskState();
}

class _TenderDeskState extends State<_TenderDesk> {
  final _search = TextEditingController();
  String _location = 'All';
  String _state = 'Rajasthan';
  String _city = 'All';
  String _deadlineFilter = 'All';
  String _metricView = 'All';
  bool _busy = false;
  bool _autoScanEnabled = false;
  Timer? _autoTimer;
  int _lastBuyerLeadScanRequest = 0;

  void _showTenderMetric(String metric) {
    setState(() {
      _search.clear();
      _location = 'All';
      _state = 'All';
      _city = 'All';
      _deadlineFilter = 'All';
      _metricView = metric;
    });
  }

  @override
  void initState() {
    super.initState();
    _lastBuyerLeadScanRequest = _buyerLeadScanRequests.value;
    _buyerLeadScanRequests.addListener(_onBuyerLeadScanRequest);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _ensureCoreTenderSources();
      if (mounted) _setAutoScan(true);
    });
  }

  void _onBuyerLeadScanRequest() {
    if (_lastBuyerLeadScanRequest == _buyerLeadScanRequests.value) return;
    _lastBuyerLeadScanRequest = _buyerLeadScanRequests.value;
    unawaited(_scanPublicTenders());
  }

  Future<void> _ensureCoreTenderSources() async {
    final core = _officialTenderSourcePack.where(
      (source) =>
          source['sourceKey'] == 'gem-public-bids' ||
          source['sourceKey'] == 'rajasthan-eproc',
    );
    try {
      final collection = FirebaseFirestore.instance.collection('leadSources');
      final existing = await collection.get();
      final byKey = {
        for (final doc in existing.docs)
          if ('${doc.data()['sourceKey'] ?? ''}'.isNotEmpty)
            '${doc.data()['sourceKey']}': doc,
      };
      final batch = FirebaseFirestore.instance.batch();
      var changes = 0;
      for (final source in core) {
        final key = '${source['sourceKey']}';
        final prior = byKey[key];
        final old = prior?.data() ?? const <String, dynamic>{};
        final needsRefresh =
            prior == null ||
            old['startUrl'] != source['startUrl'] ||
            old['adapter'] != source['adapter'] ||
            old['automationAvailable'] != true ||
            old['enabled'] != true ||
            old['termsReviewed'] != true ||
            jsonEncode(old['searchTerms'] ?? const []) !=
                jsonEncode(source['searchTerms'] ?? const []);
        if (!needsRefresh) continue;
        final ref = prior?.reference ?? collection.doc('core_$key');
        batch.set(ref, {
          ...source,
          'enabled': true,
          'termsReviewed': true,
          'termsReviewedByUid': widget.administratorUid,
          'termsReviewedAt': old['termsReviewed'] == true
              ? old['termsReviewedAt'] ?? FieldValue.serverTimestamp()
              : FieldValue.serverTimestamp(),
          'maxPagesPerRun': 1,
          'lastRunAt': null,
          'lastTenderRunAt': null,
          'createdByUid': old['createdByUid'] ?? widget.administratorUid,
          if (prior == null) 'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
        changes++;
      }
      if (changes > 0) await batch.commit();
    } catch (error) {
      if (mounted)
        _message('Could not prepare official tender sources: $error');
    }
  }

  Future<void> _manageTenderSources() async {
    await showDialog<void>(
      context: context,
      builder: (_) =>
          _LeadSourceManagerDialog(administratorUid: widget.administratorUid),
    );
  }

  @override
  void dispose() {
    _buyerLeadScanRequests.removeListener(_onBuyerLeadScanRequest);
    _autoTimer?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _setAutoScan(bool enabled) {
    _autoTimer?.cancel();
    setState(() {
      _autoScanEnabled = enabled;
    });
    if (enabled) {
      unawaited(_scanPublicTenders(automatic: true));
      _autoTimer = Timer.periodic(
        const Duration(minutes: 15),
        (_) => unawaited(_scanPublicTenders(automatic: true)),
      );
    }
  }

  Future<void> _scanPublicTenders({bool automatic = false}) async {
    if (_busy || !mounted) return;
    setState(() {
      _busy = true;
    });
    final db = FirebaseFirestore.instance;
    final runRef = db.collection('crawlRuns').doc();
    try {
      final sourceSnapshot = await db
          .collection('leadSources')
          .where('enabled', isEqualTo: true)
          .where('termsReviewed', isEqualTo: true)
          .get();
      final now = DateTime.now();
      final eligible =
          sourceSnapshot.docs.where((source) {
            final data = source.data();
            if (data['sourceType'] != 'government_tenders' ||
                (data['adapter'] != 'public_tender_table' &&
                    data['adapter'] != 'gem_public_search') ||
                data['automationAvailable'] != true) {
              return false;
            }
            final lastRun =
                _asDate(data['lastTenderRunAt']) ??
                (data['lastRunType'] == 'tender'
                    ? _asDate(data['lastRunAt'])
                    : null);
            final cooldown = automatic
                ? const Duration(minutes: 15)
                : const Duration(minutes: 2);
            return lastRun == null || now.difference(lastRun) >= cooldown;
          }).toList()..sort((a, b) {
            int priority(QueryDocumentSnapshot<Map<String, dynamic>> source) {
              return switch (source.data()['sourceKey']) {
                'rajasthan-eproc' || 'doitc-rajasthan-tenders' => 0,
                'gem-public-bids' => 1,
                _ => 2,
              };
            }

            final left =
                _asDate(a.data()['lastTenderRunAt'])?.millisecondsSinceEpoch ??
                0;
            final right =
                _asDate(b.data()['lastTenderRunAt'])?.millisecondsSinceEpoch ??
                0;
            final byOldestRun = left.compareTo(right);
            if (byOldestRun != 0) return byOldestRun;
            return priority(a).compareTo(priority(b));
          });
      final sources = eligible.take(2).toList();
      if (sources.isEmpty) {
        if (!automatic) {
          _message(
            'Official sources were checked recently. Wait two minutes before another on-demand scan.',
          );
        }
        return;
      }

      final user = FirebaseAuth.instance.currentUser;
      if (user == null)
        throw StateError('Sign in again to scan public tenders.');
      final idToken = await user.getIdToken();
      if (idToken == null || idToken.isEmpty) {
        throw StateError('Could not verify the current Admin session.');
      }
      await runRef.set({
        'runType': 'tender',
        'status': 'running',
        'requestedByUid': widget.administratorUid,
        'sourceIds': sources.map((source) => source.id).toList(),
        'startedAt': FieldValue.serverTimestamp(),
        'createdAt': FieldValue.serverTimestamp(),
        'candidateCount': 0,
        'tenderCount': 0,
      });
      final response = await http
          .post(
            Uri.base.resolve('api/lead-discovery.php'),
            headers: {
              'Authorization': 'Bearer $idToken',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({
              'sourceIds': sources.map((source) => source.id).toList(),
              'runType': 'tender',
              'force': !automatic,
            }),
          )
          .timeout(const Duration(seconds: 90));
      final payload = jsonDecode(response.body);
      if (payload is! Map<String, dynamic>) {
        throw StateError(
          'The public tender monitor returned an invalid response.',
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError('${payload['message'] ?? 'Tender scan failed.'}');
      }
      final rawTenders = payload['tenders'];
      final candidates = rawTenders is List
          ? rawTenders.whereType<Map<String, dynamic>>().toList()
          : <Map<String, dynamic>>[];
      final batch = db.batch();
      final pending =
          <(DocumentReference<Map<String, dynamic>>, Map<String, dynamic>)>[];
      final sourceById = {
        for (final source in sources) source.id: source.data(),
      };
      final existingTenderSnapshot = await db
          .collection('salesTenders')
          .where('isDeleted', isEqualTo: false)
          .get();
      final existingByNumber =
          <String, DocumentReference<Map<String, dynamic>>>{};
      for (final doc in existingTenderSnapshot.docs) {
        final existingNumber = '${doc.data()['tenderNumber'] ?? ''}'
            .trim()
            .toLowerCase();
        if (existingNumber.isNotEmpty) {
          existingByNumber.putIfAbsent(existingNumber, () => doc.reference);
        }
      }
      final seenKeys = <String>{};
      final leadRefsByNumber =
          <String, DocumentReference<Map<String, dynamic>>>{};
      var duplicateCount = 0;
      for (final item in candidates) {
        final number = '${item['tenderNumber'] ?? ''}'.trim();
        final title = '${item['title'] ?? ''}'.trim();
        final sourceId = '${item['sourceId'] ?? ''}'.trim();
        if (number.isEmpty ||
            title.isEmpty ||
            !sourceById.containsKey(sourceId))
          continue;
        final key = number.toLowerCase();
        if (!seenKeys.add(key)) {
          duplicateCount++;
          continue;
        }
        final safeId = base64UrlEncode(utf8.encode(number)).replaceAll('=', '');
        final ref =
            existingByNumber[number.toLowerCase()] ??
            db.collection('salesTenders').doc('auto_$safeId');
        pending.add((ref, item));
        leadRefsByNumber[number.toLowerCase()] = db
            .collection('salesLeads')
            .doc('tender_$safeId');
      }
      final snapshots = await Future.wait(
        pending.map((entry) => entry.$1.get()),
      );
      final leadNumbers = leadRefsByNumber.keys.toList();
      final leadSnapshots = await Future.wait(
        leadNumbers.map((number) => leadRefsByNumber[number]!.get()),
      );
      final leadSnapshotByNumber =
          <String, DocumentSnapshot<Map<String, dynamic>>>{
            for (var index = 0; index < leadNumbers.length; index++)
              leadNumbers[index]: leadSnapshots[index],
          };
      var savedCount = 0;
      var updatedCount = 0;
      var buyerLeadsAdded = 0;
      var buyerLeadsUpdated = 0;
      for (var index = 0; index < pending.length; index++) {
        final (ref, item) = pending[index];
        final before = snapshots[index].data() ?? const <String, dynamic>{};
        if (before['isDeleted'] == true) {
          duplicateCount++;
          continue;
        }
        final source = sourceById['${item['sourceId']}']!;
        final deadlineText = '${item['deadlineAt'] ?? ''}'.trim();
        final deadline = DateTime.tryParse(deadlineText);
        final priorStatus = '${before['status'] ?? 'New'}';
        final wasNew = !snapshots[index].exists;
        final previousLocation = _cleanFacetValue(before['location']);
        final itemLocation = _cleanFacetValue(item['location']);
        final sourceLocation = _cleanFacetValue(source['location']);
        final previousState = _cleanFacetValue(before['state']);
        final itemState = _cleanFacetValue(item['state']);
        final previousCity = _cleanFacetValue(before['city']);
        final itemCity = _cleanFacetValue(item['city']);
        final published = DateTime.tryParse('${item['publishedAt'] ?? ''}');
        final opening = DateTime.tryParse('${item['openingAt'] ?? ''}');
        final locationMetadataNeedsCleanup = ['location', 'state', 'city'].any((
          field,
        ) {
          final value = before[field];
          return value != null &&
              '$value'.trim().isNotEmpty &&
              _cleanFacetValue(value).isEmpty;
        });
        final changed =
            wasNew ||
            locationMetadataNeedsCleanup ||
            before['title'] != item['title'] ||
            before['buyer'] !=
                (item['buyer'] ??
                    source['buyerName'] ??
                    source['sourceName']) ||
            before['sourceUrl'] != (item['sourceUrl'] ?? source['startUrl']) ||
            before['location'] !=
                (itemLocation.isNotEmpty ? itemLocation : sourceLocation) ||
            before['division'] !=
                (item['division'] ?? source['division'] ?? 'MFD + IT') ||
            before['deadlineAt']?.toString() !=
                (deadline == null
                    ? null
                    : Timestamp.fromDate(deadline).toString()) ||
            before['state'] !=
                (itemState.isNotEmpty ? itemState : source['state']) ||
            before['city'] !=
                (itemCity.isNotEmpty ? itemCity : source['city']) ||
            _asDate(before['publishedAt'])?.millisecondsSinceEpoch !=
                published?.millisecondsSinceEpoch ||
            _asDate(before['openingAt'])?.millisecondsSinceEpoch !=
                opening?.millisecondsSinceEpoch ||
            before['applicationUrl'] != item['applicationUrl'] ||
            before['quantity'] != item['quantity'] ||
            before['description'] != item['description'] ||
            before['bidType'] != item['bidType'];

        final tenderNumberKey = '${item['tenderNumber']}'.trim().toLowerCase();
        final leadRef = leadRefsByNumber[tenderNumberKey];
        final leadSnapshot = leadSnapshotByNumber[tenderNumberKey];
        final leadBefore = leadSnapshot?.data() ?? const <String, dynamic>{};
        final buyer = '${item['buyer'] ?? source['buyerName'] ?? ''}'.trim();
        final sourceUrl = '${item['sourceUrl'] ?? source['startUrl']}'.trim();
        final productDivision =
            '${item['division'] ?? source['division'] ?? 'MFD'}'.toUpperCase();
        final leadDivision = productDivision.contains('MFD') ? 'MFD' : 'IT';
        final leadLocation = itemLocation.isNotEmpty
            ? itemLocation
            : sourceLocation;
        final leadState = itemState.isNotEmpty
            ? itemState
            : _cleanFacetValue(source['state']);
        final leadCity = itemCity.isNotEmpty
            ? itemCity
            : _cleanFacetValue(source['city']);
        final leadRefIsActive =
            leadSnapshot != null &&
            leadSnapshot.exists &&
            leadBefore['isDeleted'] != true;
        if (leadRef != null &&
            leadSnapshot != null &&
            leadBefore['isDeleted'] != true &&
            buyer.isNotEmpty &&
            sourceUrl.startsWith('https://')) {
          final leadFit =
              'Public purchase signal: ${item['title']}. Bid ${item['tenderNumber']}. '
              'Closing date: ${deadline == null ? 'not shown' : _dateKey(deadline)}. '
              'Product match: ${item['division'] ?? leadDivision}. Confirm the specifications, eligibility, and current status in the official notice.';
          final leadChanged =
              !leadRefIsActive ||
              leadBefore['organizationName'] != buyer ||
              leadBefore['division'] != leadDivision ||
              leadBefore['location'] != leadLocation ||
              leadBefore['sourceUrl'] != sourceUrl ||
              _asDate(leadBefore['deadlineAt'])?.millisecondsSinceEpoch !=
                  deadline?.millisecondsSinceEpoch ||
              leadBefore['fitReason'] != leadFit;
          if (leadChanged) {
            final firstLead = !leadRefIsActive;
            batch.set(leadRef, {
              'organizationName': buyer,
              'division': leadDivision,
              'sector':
                  '${item['sector'] ?? source['sector'] ?? 'Government procurement'}',
              'location': leadLocation,
              'state': leadState,
              'city': leadCity,
              'sourceName': '${item['sourceName'] ?? source['sourceName']}',
              'sourceUrl': sourceUrl,
              'deadlineAt': deadline == null
                  ? null
                  : Timestamp.fromDate(deadline),
              'stage': leadBefore['stage'] ?? 'Review',
              'fitReason': leadFit,
              'leadKind': 'Public tender buyer',
              'linkedTenderId': ref.id,
              'linkedTenderNumber': '${item['tenderNumber']}',
              'procurementIntent': true,
              'notes': leadBefore['notes'] ?? 'Created from a current public procurement notice. Review the official tender before contacting the buyer.',
              'emailMarketingAllowed': false,
              'whatsappMarketingAllowed': false,
              'isDeleted': false,
              'updatedByUid': widget.administratorUid,
              'updatedAt': FieldValue.serverTimestamp(),
              if (firstLead) ...{
                'createdByUid': widget.administratorUid,
                'createdAt': FieldValue.serverTimestamp(),
                'convertedCustomerId': null,
              },
            }, SetOptions(merge: true));
            if (firstLead) {
              batch.set(db.collection('salesLeadEvents').doc(), {
                'leadId': leadRef.id,
                'eventType': 'imported',
                'fromStage': '',
                'toStage': 'Review',
                'actorUid': widget.administratorUid,
                'details': 'Buyer lead created from an open, product-matched public tender.',
                'createdAt': FieldValue.serverTimestamp(),
              });
              buyerLeadsAdded++;
            } else {
              buyerLeadsUpdated++;
            }
          }
        }
        if (!changed) {
          duplicateCount++;
          continue;
        }
        batch.set(ref, {
          'title': '${item['title']}',
          'tenderNumber': '${item['tenderNumber']}',
          'buyer':
              '${item['buyer'] ?? source['buyerName'] ?? source['sourceName']}',
          'division': '${item['division'] ?? source['division'] ?? 'MFD + IT'}',
          'divisions': item['divisions'] is List
              ? List<String>.from(item['divisions'] as List)
              : ['${item['division'] ?? source['division'] ?? 'MFD'}'],
          'sector':
              '${item['sector'] ?? source['sector'] ?? 'Government procurement'}',
          'location': itemLocation.isNotEmpty
              ? itemLocation
              : sourceLocation.isNotEmpty
              ? sourceLocation
              : previousLocation,
          'state': itemState.isNotEmpty
              ? itemState
              : _cleanFacetValue(source['state']).isNotEmpty
              ? _cleanFacetValue(source['state'])
              : previousState,
          'city': itemCity.isNotEmpty ? itemCity : previousCity,
          'sourceName': '${item['sourceName'] ?? source['sourceName']}',
          'sourceUrl': '${item['sourceUrl'] ?? source['startUrl']}',
          'applicationUrl':
              '${item['applicationUrl'] ?? item['sourceUrl'] ?? ''}',
          'description': '${item['description'] ?? item['title'] ?? ''}',
          'publishedAt': published == null
              ? null
              : Timestamp.fromDate(published),
          'openingAt': opening == null ? null : Timestamp.fromDate(opening),
          'quantity': item['quantity'],
          'bidType': item['bidType'],
          'deadlineAt': deadline == null ? null : Timestamp.fromDate(deadline),
          'status': priorStatus,
          'sourceId': '${item['sourceId']}',
          'automatedImport': true,
          'isDeleted': false,
          'lastSeenAt': FieldValue.serverTimestamp(),
          'updatedByUid': widget.administratorUid,
          'updatedAt': FieldValue.serverTimestamp(),
          if (wasNew) ...{
            'createdByUid': widget.administratorUid,
            'createdAt': FieldValue.serverTimestamp(),
          },
        }, SetOptions(merge: true));
        batch.set(db.collection('salesTenderEvents').doc(), {
          'tenderId': ref.id,
          'eventType': wasNew ? 'created' : 'updated',
          'fromStatus': wasNew ? '' : priorStatus,
          'toStatus': priorStatus,
          'actorUid': widget.administratorUid,
          'details': wasNew
              ? 'Imported from an official public tender listing for manual review.'
              : 'Official listing details or deadline changed; verify the source notice.',
          'createdAt': FieldValue.serverTimestamp(),
        });
        if (wasNew) {
          savedCount++;
        } else {
          updatedCount++;
        }
      }
      if (savedCount + updatedCount + buyerLeadsAdded + buyerLeadsUpdated > 0) {
        await batch.commit();
      }
      await runRef.update({
        'status': 'complete',
        'candidateCount': candidates.length,
        'tenderCount': savedCount + updatedCount,
        'newCount': savedCount,
        'updatedCount': updatedCount,
        'duplicateCount': duplicateCount,
        'buyerLeadsAdded': buyerLeadsAdded,
        'buyerLeadsUpdated': buyerLeadsUpdated,
        'leadCount': buyerLeadsAdded + buyerLeadsUpdated,
        'finishedAt': FieldValue.serverTimestamp(),
        'sourceResults': payload['sourceResults'] ?? [],
      });
      if (mounted && !automatic) {
        _message(
          'Scan complete: $savedCount new tenders, $updatedCount updated, $buyerLeadsAdded buyer leads added, $buyerLeadsUpdated refreshed.',
        );
      }
    } catch (error) {
      try {
        final errorText = '$error';
        await runRef.set({
          'runType': 'tender',
          'status': 'failed',
          'errorSummary': errorText.substring(
            0,
            errorText.length > 350 ? 350 : errorText.length,
          ),
          'finishedAt': FieldValue.serverTimestamp(),
          'requestedByUid': widget.administratorUid,
        }, SetOptions(merge: true));
      } catch (_) {}
      if (mounted && !automatic) _message('Could not scan tenders: $error');
    } finally {
      if (mounted)
        setState(() {
          _busy = false;
        });
    }
  }

  Future<void> _editTender({
    DocumentSnapshot<Map<String, dynamic>>? document,
  }) async {
    final values = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _TenderEditor(initial: document?.data() ?? const {}),
    );
    if (values == null) return;
    setState(() {
      _busy = true;
    });
    try {
      final db = FirebaseFirestore.instance;
      final ref = document == null
          ? db.collection('salesTenders').doc()
          : db.collection('salesTenders').doc(document.id);
      final batch = db.batch();
      batch.set(ref, {
        ...values,
        'isDeleted': false,
        'updatedByUid': widget.administratorUid,
        'updatedAt': FieldValue.serverTimestamp(),
        if (document == null) ...{
          'createdByUid': widget.administratorUid,
          'createdAt': FieldValue.serverTimestamp(),
        },
      }, SetOptions(merge: true));
      batch.set(db.collection('salesTenderEvents').doc(), {
        'tenderId': ref.id,
        'eventType': document == null ? 'created' : 'updated',
        'fromStatus': document?.data()?['status'] ?? '',
        'toStatus': values['status'] ?? 'New',
        'actorUid': widget.administratorUid,
        'details': document == null
            ? 'Tender record created from an official source.'
            : 'Tender record updated.',
        'createdAt': FieldValue.serverTimestamp(),
      });
      await batch.commit();
      _message(document == null ? 'Tender saved.' : 'Tender updated.');
    } catch (error) {
      _message('Could not save the tender: $error');
    } finally {
      if (mounted)
        setState(() {
          _busy = false;
        });
    }
  }

  Future<void> _trash(DocumentSnapshot<Map<String, dynamic>> doc) async {
    final data = doc.data() ?? const <String, dynamic>{};
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Move this tender to Trash?'),
        content: const Text('It can be restored for 60 days.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Move to Trash'),
          ),
        ],
      ),
    );
    if (accepted != true) return;
    try {
      await TrashArchiveService.moveToTrash(
        sourceCollection: 'salesTenders',
        sourceId: doc.id,
        itemType: 'Government tender',
        displayName: '${data['title'] ?? data['tenderNumber'] ?? 'Tender'}',
        displayDetails: '${data['buyer'] ?? ''} · ${data['division'] ?? ''}',
        administratorUid: widget.administratorUid,
      );
      _message('Tender moved to Trash.');
    } catch (error) {
      _message('Could not move the tender to Trash: $error');
    }
  }

  void _message(String value) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(value)));
    }
  }

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance
        .collection('salesTenders')
        .where('isDeleted', isEqualTo: false)
        .orderBy('updatedAt', descending: true)
        .snapshots(),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const _SalesUnavailable(
          message: 'Tender records are unavailable until the Phase 3 Firestore rules are published.',
        );
      }
      final docs = snapshot.data?.docs ?? const [];
      final records = docs.map((doc) => doc.data()).toList();
      final locations = _locationValues(records);
      final states = _stateValues(records);
      final cities = _cityValues(records, state: _state);
      final search = _search.text.trim().toLowerCase();
      final now = DateTime.now();
      bool hasFutureDeadline(Map<String, dynamic> data) {
        final deadline = _asDate(data['deadlineAt']);
        return deadline != null && deadline.isAfter(now);
      }

      bool isOpenTender(Map<String, dynamic> data) =>
          !{'Won', 'Lost', 'No Bid', 'Closed'}.contains(data['status']) &&
          hasFutureDeadline(data);
      final visible =
          docs
              .where((doc) {
                final data = doc.data();
                if (_metricView == 'Open' && !isOpenTender(data)) return false;
                if (_metricView == 'Deadline' && !hasFutureDeadline(data)) {
                  return false;
                }
                return _matchesSearch([
                  data['title'],
                  data['tenderNumber'],
                  data['buyer'],
                  data['sector'],
                  data['location'],
                  data['city'],
                  data['state'],
                  data['division'],
                  data['sourceName'],
                  data['description'],
                ], search);
              })
              .where(
                (doc) => _matchesLocationFilters(
                  doc.data(),
                  location: _location,
                  state: _state,
                  city: _city,
                ),
              )
              .where(
                (doc) =>
                    _matchesDeadline(doc.data()['deadlineAt'], _deadlineFilter),
              )
              .toList()
            ..sort(_compareDiscoveryPriority);
      final open = docs.where((doc) => isOpenTender(doc.data())).length;
      final deadlines = docs
          .where((doc) => hasFutureDeadline(doc.data()))
          .length;
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _SalesMetric(
                        label: 'Open tenders',
                        value: '$open',
                        selected: _metricView == 'Open',
                        onTap: () => _showTenderMetric('Open'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _SalesMetric(
                        label: 'With deadline',
                        value: '$deadlines',
                        selected: _metricView == 'Deadline',
                        onTap: () => _showTenderMetric('Deadline'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _SalesMetric(
                        label: 'Tracked',
                        value: '${docs.length}',
                        selected: _metricView == 'Tracked',
                        onTap: () => _showTenderMetric('Tracked'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 4, 8, 6),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.radar_rounded,
                              size: 20,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'Auto-check public tenders',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelLarge
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  Text(
                                    'Every 15 minutes while this portal is open',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            Switch.adaptive(
                              value: _autoScanEnabled,
                              onChanged: _busy ? null : _setAutoScan,
                            ),
                          ],
                        ),
                        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                          stream: FirebaseFirestore.instance
                              .collection('crawlRuns')
                              .orderBy('createdAt', descending: true)
                              .limit(12)
                              .snapshots(),
                          builder: (context, runs) {
                            QueryDocumentSnapshot<Map<String, dynamic>>?
                            lastRun;
                            for (final run in runs.data?.docs ?? const []) {
                              if (run.data()['runType'] == 'tender') {
                                lastRun = run;
                                break;
                              }
                            }
                            if (lastRun == null) {
                              return Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  'No tender scan recorded yet',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              );
                            }
                            final run = lastRun.data();
                            final status = '${run['status'] ?? 'unknown'}';
                            final counts =
                                '${run['newCount'] ?? 0} new tenders · ${run['updatedCount'] ?? 0} updated · ${run['buyerLeadsAdded'] ?? 0} buyer leads';
                            final results = run['sourceResults'] is List
                                ? (run['sourceResults'] as List)
                                      .whereType<Map>()
                                      .map((source) {
                                        final name =
                                            '${source['sourceName'] ?? 'Source'}';
                                        final sourceStatus =
                                            '${source['status'] ?? 'unknown'}';
                                        if (sourceStatus == 'complete') {
                                          return '$name: ${source['tenderCount'] ?? 0} matches';
                                        }
                                        return '$name: ${source['reason'] ?? sourceStatus}';
                                      })
                                      .join(' · ')
                                : '';
                            final error = '${run['errorSummary'] ?? ''}'.trim();
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      status == 'complete'
                                          ? Icons.check_circle_outline
                                          : Icons.info_outline,
                                      size: 18,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .primary,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Latest scan: $status · $counts',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                                if (results.isNotEmpty || error.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      left: 26,
                                      top: 2,
                                    ),
                                    child: Text(
                                      error.isNotEmpty ? error : results,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final searchWidth = constraints.maxWidth >= 1280
                        ? 330.0
                        : constraints.maxWidth >= 900
                        ? 250.0
                        : constraints.maxWidth;
                    return Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                          width: searchWidth,
                          height: 42,
                          child: TextField(
                            controller: _search,
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              isDense: true,
                              prefixIcon: Icon(Icons.search),
                              hintText: 'Search tenders',
                            ),
                          ),
                        ),
                        _locationDropdown(
                          context: context,
                          label: 'Location',
                          value: _location,
                          options: locations,
                          onChanged: (value) => setState(() {
                            _location = value;
                          }),
                        ),
                        _locationDropdown(
                          context: context,
                          label: 'State',
                          value: _state,
                          options: states,
                          onChanged: (value) => setState(() {
                            _state = value;
                            _city = 'All';
                          }),
                        ),
                        _locationDropdown(
                          context: context,
                          label: 'City',
                          value: _city,
                          options: cities,
                          onChanged: (value) => setState(() {
                            _city = value;
                          }),
                        ),
                        _rajasthanFocusChip(),
                        _filterMenu(
                          'Deadline',
                          _deadlineFilter,
                          const [
                            'All',
                            'Next 7 days',
                            'Next 30 days',
                            'Expired',
                            'No deadline',
                          ],
                          (value) => setState(() {
                            _deadlineFilter = value;
                          }),
                        ),
                        OutlinedButton.icon(
                          onPressed: _manageTenderSources,
                          icon: const Icon(Icons.source_outlined),
                          label: const Text('Sources'),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: _busy ? null : () => _scanPublicTenders(),
                          icon: const Icon(Icons.radar_rounded),
                          label: const Text('Scan now'),
                        ),
                        FilledButton.icon(
                          onPressed: _busy ? null : () => _editTender(),
                          icon: const Icon(Icons.add),
                          label: const Text('Record tender'),
                        ),
                        const Tooltip(
                          message: 'Official public notices only. Tender review, account login, OTP, captcha, and bid submission remain manual.',
                          child: Icon(Icons.info_outline_rounded, size: 19),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
          if (_busy) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: snapshot.connectionState == ConnectionState.waiting
                ? const Center(child: CircularProgressIndicator())
                : visible.isEmpty
                ? const _SalesEmpty(
                    icon: Icons.gavel_outlined,
                    title: 'No tenders recorded',
                    detail: 'Open an official tender page and add the bid details for review.',
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 20),
                    itemCount: visible.length,
                    itemBuilder: (context, index) {
                      final doc = visible[index];
                      return _TenderCard(
                        document: doc,
                        onOpen: () => _openTender(context, doc),
                        onEdit: () => _editTender(document: doc),
                        onTrash: () => _trash(doc),
                      );
                    },
                  ),
          ),
        ],
      );
    },
  );
}

class _LeadEditor extends StatefulWidget {
  const _LeadEditor({required this.initial});
  final Map<String, dynamic> initial;

  @override
  State<_LeadEditor> createState() => _LeadEditorState();
}

class _LeadEditorState extends State<_LeadEditor> {
  final _form = GlobalKey<FormState>();
  final Map<String, TextEditingController> _fields = {};
  String _division = 'MFD';
  String _stage = 'New';
  DateTime? _followUp;
  bool _emailAllowed = false;
  bool _whatsappAllowed = false;

  static const _fieldNames = <String, String>{
    'organizationName': 'Organization name',
    'sector': 'Sector',
    'location': 'City / target area',
    'website': 'Website',
    'businessAddress': 'Public business address',
    'contactPerson': 'Public business contact (optional)',
    'businessEmail': 'Business email',
    'businessPhone': 'Business phone',
    'sourceName': 'Source name',
    'sourceUrl': 'Source URL / evidence',
    'productsPitched': 'MFD / IT products or services pitched',
    'fitReason': 'Fit reason / supporting evidence',
    'nextAction': 'Next action',
    'permissionEvidence': 'Marketing permission evidence (if applicable)',
    'driveFolderUrl': 'Google Drive folder / document link',
    'notes': 'Notes',
  };

  @override
  void initState() {
    super.initState();
    for (final field in _fieldNames.keys) {
      _fields[field] = TextEditingController(
        text: '${widget.initial[field] ?? ''}',
      );
    }
    _division = '${widget.initial['division'] ?? 'MFD'}';
    _stage = _leadStages.contains(widget.initial['stage'])
        ? '${widget.initial['stage']}'
        : 'New';
    _followUp = _asDate(widget.initial['followUpAt']);
    _emailAllowed = widget.initial['emailMarketingAllowed'] == true;
    _whatsappAllowed = widget.initial['whatsappMarketingAllowed'] == true;
  }

  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _chooseFollowUp() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _followUp ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 8),
    );
    if (picked != null)
      setState(() {
        _followUp = picked;
      });
  }

  String? _validateUrl(String? input, {bool drive = false}) {
    final value = (input ?? '').trim();
    if (value.isEmpty) return null;
    final uri = Uri.tryParse(value);
    if (uri == null || !{'http', 'https'}.contains(uri.scheme)) {
      return 'Enter a full https:// link.';
    }
    if (drive &&
        !{
          'drive.google.com',
          'docs.google.com',
        }.contains(uri.host.toLowerCase())) {
      return 'Use a Google Drive or Google Docs link.';
    }
    return null;
  }

  void _save() {
    if (!(_form.currentState?.validate() ?? false)) return;
    if ((_emailAllowed || _whatsappAllowed) &&
        _fields['permissionEvidence']!.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Record the source of permission before marking a channel eligible.',
          ),
        ),
      );
      return;
    }
    Navigator.pop(context, {
      for (final entry in _fields.entries) entry.key: entry.value.text.trim(),
      'division': _division,
      'stage': _stage,
      'emailMarketingAllowed': _emailAllowed,
      'whatsappMarketingAllowed': _whatsappAllowed,
      'followUpAt': _followUp == null ? null : Timestamp.fromDate(_followUp!),
      'followUpDate': _followUp == null ? '' : _dateKey(_followUp!),
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.initial.isEmpty ? 'Add sales lead' : 'Edit sales lead'),
    content: SizedBox(
      width: 540,
      child: Form(
        key: _form,
        child: ListView(
          shrinkWrap: true,
          children: [
            DropdownButtonFormField<String>(
              value: _division,
              decoration: const InputDecoration(labelText: 'Business division'),
              items: const [
                DropdownMenuItem(value: 'MFD', child: Text('MFD')),
                DropdownMenuItem(value: 'IT', child: Text('IT')),
              ],
              onChanged: (value) => setState(() {
                _division = value ?? 'MFD';
              }),
            ),
            DropdownButtonFormField<String>(
              value: _stage,
              decoration: const InputDecoration(labelText: 'Pipeline stage'),
              items: _leadStages
                  .map(
                    (value) =>
                        DropdownMenuItem(value: value, child: Text(value)),
                  )
                  .toList(),
              onChanged: (value) => setState(() {
                _stage = value ?? 'New';
              }),
            ),
            for (final field in _fieldNames.entries)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: TextFormField(
                  controller: _fields[field.key],
                  maxLines:
                      {
                        'notes',
                        'fitReason',
                        'productsPitched',
                        'permissionEvidence',
                      }.contains(field.key)
                      ? 3
                      : 1,
                  decoration: InputDecoration(labelText: field.value),
                  validator: field.key == 'organizationName'
                      ? (value) => (value ?? '').trim().isEmpty
                            ? 'Organization name is required.'
                            : null
                      : field.key == 'website' || field.key == 'sourceUrl'
                      ? _validateUrl
                      : field.key == 'driveFolderUrl'
                      ? (value) => _validateUrl(value, drive: true)
                      : null,
                ),
              ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _chooseFollowUp,
              icon: const Icon(Icons.calendar_month_outlined),
              label: Text(
                _followUp == null
                    ? 'Choose follow-up date'
                    : 'Follow-up · ${_dateKey(_followUp!)}',
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: _emailAllowed,
              onChanged: (value) => setState(() {
                _emailAllowed = value;
              }),
              title: const Text('Email marketing permission recorded'),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: _whatsappAllowed,
              onChanged: (value) => setState(() {
                _whatsappAllowed = value;
              }),
              title: const Text('WhatsApp marketing permission recorded'),
            ),
            const Text(
              'This only records evidence. It does not send a message. A public contact detail alone is not permission.',
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save lead')),
    ],
  );
}

class _TenderEditor extends StatefulWidget {
  const _TenderEditor({required this.initial});
  final Map<String, dynamic> initial;

  @override
  State<_TenderEditor> createState() => _TenderEditorState();
}

class _TenderEditorState extends State<_TenderEditor> {
  final _form = GlobalKey<FormState>();
  final Map<String, TextEditingController> _fields = {};
  String _division = 'MFD';
  String _status = 'New';
  DateTime? _deadline;

  static const _fieldNames = <String, String>{
    'title': 'Tender title',
    'tenderNumber': 'Tender / bid number',
    'buyer': 'Buyer / department',
    'location': 'Location / work area',
    'state': 'State',
    'city': 'City',
    'sector': 'Category / sector',
    'officialUrl': 'Official tender URL',
    'eligibilityChecklist': 'Eligibility / required document checklist',
    'fitReason': 'MFD / IT fit and evidence',
    'driveFolderUrl': 'Google Drive tender folder',
    'notes': 'Notes / owner follow-up',
  };

  @override
  void initState() {
    super.initState();
    for (final field in _fieldNames.keys) {
      _fields[field] = TextEditingController(
        text: '${widget.initial[field] ?? ''}',
      );
    }
    _division = '${widget.initial['division'] ?? 'MFD'}';
    _status = _tenderStatuses.contains(widget.initial['status'])
        ? '${widget.initial['status']}'
        : 'New';
    _deadline = _asDate(widget.initial['deadlineAt']);
  }

  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _chooseDeadline() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _deadline ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 8),
    );
    if (picked != null)
      setState(() {
        _deadline = picked;
      });
  }

  String? _validateLink(String? input, {bool drive = false}) {
    final value = (input ?? '').trim();
    if (value.isEmpty) return null;
    final uri = Uri.tryParse(value);
    if (uri == null || !{'http', 'https'}.contains(uri.scheme))
      return 'Enter a full https:// link.';
    if (drive &&
        !{
          'drive.google.com',
          'docs.google.com',
        }.contains(uri.host.toLowerCase()))
      return 'Use a Google Drive or Google Docs link.';
    return null;
  }

  void _save() {
    if (!(_form.currentState?.validate() ?? false)) return;
    Navigator.pop(context, {
      for (final entry in _fields.entries) entry.key: entry.value.text.trim(),
      'division': _division,
      'status': _status,
      'source': 'Official tender page',
      'deadlineAt': _deadline == null ? null : Timestamp.fromDate(_deadline!),
      'deadlineDate': _deadline == null ? '' : _dateKey(_deadline!),
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.initial.isEmpty ? 'Record tender' : 'Edit tender'),
    content: SizedBox(
      width: 540,
      child: Form(
        key: _form,
        child: ListView(
          shrinkWrap: true,
          children: [
            DropdownButtonFormField<String>(
              value: _division,
              decoration: const InputDecoration(labelText: 'Division'),
              items: const [
                DropdownMenuItem(value: 'MFD', child: Text('MFD')),
                DropdownMenuItem(value: 'IT', child: Text('IT')),
              ],
              onChanged: (value) => setState(() {
                _division = value ?? 'MFD';
              }),
            ),
            DropdownButtonFormField<String>(
              value: _status,
              decoration: const InputDecoration(labelText: 'Tender status'),
              items: _tenderStatuses
                  .map((v) => DropdownMenuItem(value: v, child: Text(v)))
                  .toList(),
              onChanged: (value) => setState(() {
                _status = value ?? 'New';
              }),
            ),
            for (final field in _fieldNames.entries)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: TextFormField(
                  controller: _fields[field.key],
                  maxLines:
                      {
                        'eligibilityChecklist',
                        'fitReason',
                        'notes',
                      }.contains(field.key)
                      ? 4
                      : 1,
                  decoration: InputDecoration(labelText: field.value),
                  validator: field.key == 'title'
                      ? (value) => (value ?? '').trim().isEmpty
                            ? 'Tender title is required.'
                            : null
                      : field.key == 'officialUrl'
                      ? _validateLink
                      : field.key == 'driveFolderUrl'
                      ? (value) => _validateLink(value, drive: true)
                      : null,
                ),
              ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _chooseDeadline,
              icon: const Icon(Icons.calendar_month_outlined),
              label: Text(
                _deadline == null
                    ? 'Choose bid closing date'
                    : 'Deadline · ${_dateKey(_deadline!)}',
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Record and review tenders manually from the official portal. The app does not log in, make declarations, or submit bids.',
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save tender')),
    ],
  );
}

class _LeadCard extends StatelessWidget {
  const _LeadCard({
    required this.document,
    required this.onOpen,
    required this.onEdit,
    required this.onTrash,
  });
  final QueryDocumentSnapshot<Map<String, dynamic>> document;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final VoidCallback onTrash;

  @override
  Widget build(BuildContext context) {
    final data = document.data();
    final followUp = _asDate(data['followUpAt']);
    return Card(
      child: ListTile(
        onTap: onOpen,
        leading: CircleAvatar(
          child: Icon(
            data['division'] == 'IT'
                ? Icons.computer_outlined
                : Icons.print_outlined,
          ),
        ),
        title: Text(
          '${data['organizationName'] ?? 'Organization'}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Text(
            [
              if ('${data['leadKind'] ?? ''}'.isNotEmpty)
                'Purchase intent · Bid ${data['linkedTenderNumber'] ?? ''}',
              '${data['division'] ?? ''} · ${data['sector'] ?? 'Sector not set'}',
              '${_displayRecordLocation(data)} · ${data['stage'] ?? 'New'}',
              if (_asDate(data['deadlineAt']) != null)
                'Bid deadline · ${_dateKey(_asDate(data['deadlineAt'])!)}',
              if (followUp != null) 'Follow-up · ${_dateKey(followUp)}',
              if ('${data['convertedCustomerId'] ?? ''}'.isNotEmpty)
                'Linked to customer directory',
            ].join('\n'),
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if ('${data['sourceUrl'] ?? ''}'.startsWith('https://'))
              IconButton(
                tooltip: 'Open source / application link',
                onPressed: () => _openWebLink('${data['sourceUrl']}'),
                icon: const Icon(Icons.open_in_new_rounded),
              ),
            PopupMenuButton<String>(
              onSelected: (value) => value == 'edit' ? onEdit() : onTrash(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit lead')),
                PopupMenuItem(value: 'trash', child: Text('Move to Trash')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TenderCard extends StatelessWidget {
  const _TenderCard({
    required this.document,
    required this.onOpen,
    required this.onEdit,
    required this.onTrash,
  });
  final QueryDocumentSnapshot<Map<String, dynamic>> document;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final VoidCallback onTrash;

  @override
  Widget build(BuildContext context) {
    final data = document.data();
    final deadline = _asDate(data['deadlineAt']);
    final storedStatus = '${data['status'] ?? 'New'}';
    final status =
        deadline != null &&
            deadline.isBefore(DateTime.now()) &&
            {'New', 'Open'}.contains(storedStatus)
        ? 'Deadline passed'
        : storedStatus;
    return Card(
      child: ListTile(
        onTap: onOpen,
        leading: const CircleAvatar(child: Icon(Icons.gavel_outlined)),
        title: Text(
          '${data['title'] ?? 'Tender'}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          [
            '${data['tenderNumber'] ?? 'Bid number not set'} · ${data['division'] ?? ''}',
            '${data['buyer'] ?? 'Buyer not set'} · $status',
            'Location · ${_displayRecordLocation(data)}',
            if (deadline != null) 'Deadline · ${_dateKey(deadline)}',
          ].join('\n'),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if ('${data['officialUrl'] ?? data['sourceUrl'] ?? data['applicationUrl'] ?? ''}'
                .startsWith('https://'))
              IconButton(
                tooltip: 'Open official tender / apply link',
                onPressed: () => _openWebLink(
                  '${data['officialUrl'] ?? data['sourceUrl'] ?? data['applicationUrl']}',
                ),
                icon: const Icon(Icons.open_in_new_rounded),
              ),
            PopupMenuButton<String>(
              onSelected: (value) => value == 'edit' ? onEdit() : onTrash(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit tender')),
                PopupMenuItem(value: 'trash', child: Text('Move to Trash')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _openTender(
  BuildContext context,
  DocumentSnapshot<Map<String, dynamic>> document,
) async {
  final data = document.data() ?? const <String, dynamic>{};
  final noticeUrl = '${data['officialUrl'] ?? data['sourceUrl'] ?? ''}'.trim();
  final applyUrl = '${data['applicationUrl'] ?? noticeUrl}'.trim();
  final isGem = '${data['sourceName'] ?? ''}'.toLowerCase().contains('gem');
  final isRajasthanEproc = '${data['sourceName'] ?? ''}'.toLowerCase().contains(
    'rajasthan eprocurement',
  );
  final deadline = _asDate(data['deadlineAt']);
  final storedStatus = '${data['status'] ?? 'New'}';
  final status =
      deadline != null &&
          deadline.isBefore(DateTime.now()) &&
          {'New', 'Open'}.contains(storedStatus)
      ? 'Deadline passed'
      : storedStatus;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text('${data['title'] ?? 'Tender'}'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _DetailLine('Bid number', '${data['tenderNumber'] ?? ''}'),
              _DetailLine('Buyer', '${data['buyer'] ?? ''}'),
              _DetailLine('Location', _displayRecordLocation(data)),
              _DetailLine('State', '${_recordState(data) ?? ''}'),
              _DetailLine('City', '${_recordCity(data) ?? ''}'),
              _DetailLine('Division', '${data['division'] ?? ''}'),
              _DetailLine('Status', status),
              _DetailLine('Published', _formattedTime(data['publishedAt'])),
              _DetailLine(
                'Bid closing deadline',
                _formattedTime(data['deadlineAt']),
              ),
              _DetailLine('Bid opening', _formattedTime(data['openingAt'])),
              _DetailLine(
                'Quantity',
                '${data['quantity'] ?? 'Not shown in listing'}',
              ),
              _DetailLine(
                'Bid type',
                '${data['bidType'] ?? 'Not shown in listing'}',
              ),
              _DetailLine('Category', '${data['sector'] ?? ''}'),
              _DetailLine(
                'Notice / item details',
                '${data['description'] ?? data['title'] ?? ''}',
              ),
              _DetailLine(
                'Estimated value',
                '${data['estimatedValue'] ?? 'Not shown in public listing'}',
              ),
              _DetailLine(
                'Eligibility checklist',
                '${data['eligibilityChecklist'] ?? 'Check the official notice for eligibility and required documents.'}',
              ),
              if (isRajasthanEproc)
                _DetailLine(
                  'How to open',
                  'Open the official Rajasthan tender register and search this bid number. Sign-in and submission remain manual.',
                ),
              _DetailLine(
                'Source',
                '${data['sourceName'] ?? 'Official source'}',
              ),
              _DetailLine('Fit notes', '${data['fitReason'] ?? ''}'),
              _DetailLine('Notes', '${data['notes'] ?? ''}'),
              if (noticeUrl.isNotEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => _openWebLink(noticeUrl),
                    icon: const Icon(Icons.open_in_new),
                    label: Text(
                      isGem
                          ? 'View GeM bid notice'
                          : isRajasthanEproc
                          ? 'Open Rajasthan tender register'
                          : 'Open official tender / apply',
                    ),
                  ),
                ),
              if (applyUrl.isNotEmpty && applyUrl != noticeUrl)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => _openWebLink(applyUrl),
                    icon: const Icon(Icons.open_in_new),
                    label: Text(
                      isGem
                          ? 'Open GeM to apply (sign-in required)'
                          : 'Open official application page',
                    ),
                  ),
                ),
              if ('${data['driveFolderUrl'] ?? ''}'.trim().isNotEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => _openDrive('${data['driveFolderUrl']}'),
                    icon: const Icon(Icons.folder_open_outlined),
                    label: const Text('Open Google Drive documents'),
                  ),
                ),
              const SizedBox(height: 8),
              Text('Activity', style: Theme.of(context).textTheme.titleMedium),
              SizedBox(
                height: 150,
                child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: FirebaseFirestore.instance
                      .collection('salesTenderEvents')
                      .where('tenderId', isEqualTo: document.id)
                      .orderBy('createdAt', descending: true)
                      .limit(20)
                      .snapshots(),
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return const Text('Tender history is unavailable.');
                    }
                    final events = snapshot.data?.docs ?? const [];
                    if (events.isEmpty) return const Text('No activity yet.');
                    return ListView(
                      children: events.map((event) {
                        final item = event.data();
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            '${item['details'] ?? item['eventType'] ?? 'Updated'}',
                          ),
                          subtitle: Text(_formattedTime(item['createdAt'])),
                        );
                      }).toList(),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

class _LeadDiscoveryCard extends StatelessWidget {
  const _LeadDiscoveryCard({
    required this.onRun,
    required this.onManageSources,
  });

  final VoidCallback onRun;
  final VoidCallback onManageSources;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [scheme.secondaryContainer, scheme.primaryContainer],
        ),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: scheme.outline),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final actions = Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              OutlinedButton.icon(
                onPressed: onManageSources,
                icon: const Icon(Icons.tune_rounded, size: 17),
                label: const Text('Manage sources'),
              ),
              FilledButton.icon(
                onPressed: onRun,
                icon: const Icon(Icons.radar_rounded, size: 17),
                label: const Text('Find buyer leads'),
              ),
            ],
          );
          final summary = Row(
            children: [
              Icon(Icons.radar_rounded, color: scheme.primary, size: 22),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Purchase-intent leads',
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      'Official MFD/IT notices · buyer and bid links included',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          );
          if (constraints.maxWidth < 720) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [summary, const SizedBox(height: 6), actions],
            );
          }
          return Row(
            children: [
              Expanded(child: summary),
              const SizedBox(width: 10),
              actions,
            ],
          );
        },
      ),
    );
  }
}

class _LeadSourceManagerDialog extends StatefulWidget {
  const _LeadSourceManagerDialog({required this.administratorUid});

  final String administratorUid;

  @override
  State<_LeadSourceManagerDialog> createState() =>
      _LeadSourceManagerDialogState();
}

class _LeadSourceManagerDialogState extends State<_LeadSourceManagerDialog> {
  bool _saving = false;

  Future<void> _addOfficialSourcePack() async {
    setState(() {
      _saving = true;
    });
    try {
      final collection = FirebaseFirestore.instance.collection('leadSources');
      final existing = await collection.get();
      final existingByKey = {
        for (final doc in existing.docs)
          if ('${doc.data()['sourceKey'] ?? ''}'.isNotEmpty)
            '${doc.data()['sourceKey']}': doc,
      };
      final batch = FirebaseFirestore.instance.batch();
      var added = 0;
      var upgraded = 0;
      for (final source in _officialTenderSourcePack) {
        final key = '${source['sourceKey']}';
        final prior = existingByKey[key];
        if (prior != null) {
          if (key == 'gem-public-bids' &&
              prior.data()['adapter'] != 'gem_public_search') {
            batch.update(prior.reference, {
              'adapter': 'gem_public_search',
              'searchTerms': source['searchTerms'],
              'updatedAt': FieldValue.serverTimestamp(),
            });
            upgraded++;
          }
          continue;
        }
        batch.set(collection.doc(), {
          ...source,
          'enabled': false,
          'termsReviewed': false,
          'maxPagesPerRun': 1,
          'createdByUid': widget.administratorUid,
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
        added++;
      }
      if (added > 0 || upgraded > 0) await batch.commit();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              added == 0 && upgraded == 0
                  ? 'Official tender sources are already current.'
                  : 'Added $added sources and upgraded $upgraded. Review each source before enabling it.',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not add the official sources: $error')),
        );
      }
    } finally {
      if (mounted)
        setState(() {
          _saving = false;
        });
    }
  }

  Future<void> _reviewAndEnable(
    QueryDocumentSnapshot<Map<String, dynamic>> source,
  ) async {
    final data = source.data();
    final reviewUrl = '${data['policyUrl'] ?? data['startUrl'] ?? ''}';
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Review ${data['sourceName'] ?? 'this source'}'),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${data['reviewNote'] ?? 'Review the website rules before enabling limited public-page monitoring.'}',
              ),
              const SizedBox(height: 10),
              SelectableText('${data['startUrl'] ?? ''}'),
              const SizedBox(height: 6),
              SelectableText('Rules / policy: $reviewUrl'),
              const SizedBox(height: 14),
              Text(
                'The monitor reads only the listed public page, checks robots.txt, pauses between pages, and saves tender notices for manual review.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          OutlinedButton.icon(
            onPressed: reviewUrl.isEmpty
                ? null
                : () => launchUrl(
                    Uri.parse(reviewUrl),
                    mode: LaunchMode.externalApplication,
                  ),
            icon: const Icon(Icons.open_in_new),
            label: const Text('Open source rules'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(
              data['automationAvailable'] == true
                  ? 'I reviewed · enable'
                  : 'I reviewed · save',
            ),
          ),
        ],
      ),
    );
    if (accepted != true) return;
    try {
      await source.reference.update({
        'termsReviewed': true,
        'termsReviewedByUid': widget.administratorUid,
        'termsReviewedAt': FieldValue.serverTimestamp(),
        'enabled': data['automationAvailable'] == true,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save the source review: $error')),
        );
      }
    }
  }

  Future<void> _addSource() async {
    final values = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => const _LeadSourceEditorDialog(),
    );
    if (values == null) return;
    setState(() {
      _saving = true;
    });
    try {
      await FirebaseFirestore.instance.collection('leadSources').add({
        ...values,
        'sourceType': 'lead_directory',
        'adapter': 'generic',
        'automationAvailable': true,
        'termsReviewed': true,
        'termsReviewedByUid': widget.administratorUid,
        'termsReviewedAt': FieldValue.serverTimestamp(),
        'enabled': true,
        'maxPagesPerRun': 3,
        'createdByUid': widget.administratorUid,
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save source: $error')),
        );
      }
    } finally {
      if (mounted)
        setState(() {
          _saving = false;
        });
    }
  }

  Future<void> _setEnabled(
    QueryDocumentSnapshot<Map<String, dynamic>> source,
    bool enabled,
  ) async {
    try {
      await source.reference.update({
        'enabled': enabled,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update source: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Public source monitor'),
    content: SizedBox(
      width: 640,
      height: 420,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'GeM, Rajasthan eProcurement, and Rajasthan DoIT&C can be reviewed for public, read-only scans. The portal checks at most two sources per scan and rotates by oldest scan time; login, CAPTCHA, and bid submission stay manual.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('leadSources')
                  .orderBy('createdAt', descending: true)
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const _SalesUnavailable(
                    message: 'Discovery sources are unavailable.',
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final sources = snapshot.data!.docs;
                if (sources.isEmpty) {
                  return const _SalesEmpty(
                    icon: Icons.travel_explore_rounded,
                    title: 'No sources approved yet',
                    detail: 'Add an organization directory or public business website to begin.',
                  );
                }
                return ListView.separated(
                  itemCount: sources.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (context, index) {
                    final source = sources[index];
                    final data = source.data();
                    final enabled = data['enabled'] == true;
                    final reviewed = data['termsReviewed'] == true;
                    final autoAvailable = data['automationAvailable'] == true;
                    return Card(
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Column(
                          children: [
                            SwitchListTile.adaptive(
                              value: enabled,
                              onChanged: !reviewed || !autoAvailable
                                  ? null
                                  : (value) => _setEnabled(source, value),
                              secondary: CircleAvatar(
                                child: Icon(
                                  data['division'] == 'IT'
                                      ? Icons.devices_other_outlined
                                      : data['sourceType'] ==
                                            'government_tenders'
                                      ? Icons.gavel_rounded
                                      : Icons.print_outlined,
                                ),
                              ),
                              title: Text(
                                '${data['sourceName'] ?? 'Public source'}',
                              ),
                              subtitle: Text(
                                '${data['sector'] ?? data['sourceType'] ?? ''} · ${data['location'] ?? ''}\n${data['domain'] ?? data['startUrl'] ?? ''}\n${!autoAvailable
                                    ? 'Official link only · automated listing access not verified'
                                    : reviewed
                                    ? 'Reviewed · ${enabled ? 'enabled' : 'paused'}'
                                    : 'Access rules need review'}',
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (!reviewed)
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton.icon(
                                  onPressed: _saving
                                      ? null
                                      : () => _reviewAndEnable(source),
                                  icon: const Icon(Icons.policy_outlined),
                                  label: const Text('Review source rules'),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          if (_saving) const LinearProgressIndicator(minHeight: 2),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
      OutlinedButton.icon(
        onPressed: _saving ? null : _addOfficialSourcePack,
        icon: const Icon(Icons.account_tree_outlined),
        label: const Text('Add official tender pack'),
      ),
      FilledButton.icon(
        onPressed: _saving ? null : _addSource,
        icon: const Icon(Icons.add_link_rounded),
        label: const Text('Add source'),
      ),
    ],
  );
}

class _LeadSourceEditorDialog extends StatefulWidget {
  const _LeadSourceEditorDialog();

  @override
  State<_LeadSourceEditorDialog> createState() =>
      _LeadSourceEditorDialogState();
}

class _LeadSourceEditorDialogState extends State<_LeadSourceEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _startUrl = TextEditingController();
  final _policyUrl = TextEditingController();
  final _sector = TextEditingController();
  final _location = TextEditingController();
  final _keywords = TextEditingController();
  String _division = 'MFD';
  bool _termsReviewed = false;

  @override
  void dispose() {
    _name.dispose();
    _startUrl.dispose();
    _policyUrl.dispose();
    _sector.dispose();
    _location.dispose();
    _keywords.dispose();
    super.dispose();
  }

  String? _httpsUrl(String? value) {
    final uri = Uri.tryParse(value?.trim() ?? '');
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return 'Enter a valid public HTTPS URL.';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add a public website source'),
    content: SizedBox(
      width: 540,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.65,
        ),
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: _name,
                  decoration: const InputDecoration(
                    labelText: 'Source name',
                    hintText: 'Jaipur hospital directory',
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Enter a name for this source.'
                      : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _startUrl,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'Public listing or directory URL',
                    hintText: 'https://example.org/directory',
                  ),
                  validator: _httpsUrl,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _policyUrl,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'Terms or crawling policy URL',
                    hintText: 'https://example.org/terms',
                  ),
                  validator: _httpsUrl,
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _division,
                  decoration: const InputDecoration(
                    labelText: 'Business division',
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'MFD',
                      child: Text('MFD solutions'),
                    ),
                    DropdownMenuItem(value: 'IT', child: Text('IT solutions')),
                  ],
                  onChanged: (value) {
                    if (value != null)
                      setState(() {
                        _division = value;
                      });
                  },
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _sector,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Industry or organization type',
                    hintText: 'Hospitals, schools, manufacturers…',
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Enter an industry or organization type.'
                      : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _location,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'City or region',
                    hintText: 'Jaipur, Rajasthan',
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Enter a city or region.'
                      : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _keywords,
                  decoration: const InputDecoration(
                    labelText: 'Relevant words (optional)',
                    hintText: 'printer, procurement, IT services',
                  ),
                ),
                const SizedBox(height: 6),
                CheckboxListTile(
                  value: _termsReviewed,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  onChanged: (value) => setState(() {
                    _termsReviewed = value ?? false;
                  }),
                  title: const Text('I reviewed the terms and robots.txt'),
                  subtitle: const Text(
                    'Confirm this source permits limited collection of public organization information.',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton.icon(
        onPressed: () {
          if (!_formKey.currentState!.validate()) return;
          if (!_termsReviewed) return;
          final start = Uri.parse(_startUrl.text.trim());
          Navigator.pop(context, {
            'sourceName': _name.text.trim(),
            'startUrl': start.toString(),
            'domain': start.host.toLowerCase(),
            'policyUrl': _policyUrl.text.trim(),
            'division': _division,
            'sector': _sector.text.trim(),
            'location': _location.text.trim(),
            'keywords': _keywords.text
                .split(',')
                .map((value) => value.trim())
                .where((value) => value.isNotEmpty)
                .toList(),
          });
        },
        icon: const Icon(Icons.add_link_rounded),
        label: const Text('Save approved source'),
      ),
    ],
  );
}

class _SalesMetric extends StatelessWidget {
  const _SalesMetric({
    required this.label,
    required this.value,
    this.icon = Icons.insights_outlined,
    this.highlight = false,
    this.selected = false,
    this.onTap,
  });
  final String label;
  final String value;
  final IconData icon;
  final bool highlight;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tint = highlight ? scheme.error : scheme.primary;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: highlight
          ? scheme.errorContainer.withValues(alpha: 0.45)
          : selected
          ? scheme.primaryContainer.withValues(alpha: 0.5)
          : scheme.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: selected ? scheme.primary : scheme.outline,
          width: selected ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: 0.11),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 17, color: tint),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      value,
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w800, height: 1),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SalesEmpty extends StatelessWidget {
  const _SalesEmpty({
    required this.icon,
    required this.title,
    required this.detail,
  });
  final IconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.secondaryContainer,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(
              icon,
              size: 30,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurface,
              fontWeight: FontWeight.w700,
              decoration: TextDecoration.none,
            ),
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Text(
              detail,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                decoration: TextDecoration.none,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _SalesUnavailable extends StatelessWidget {
  const _SalesUnavailable({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(message, textAlign: TextAlign.center),
    ),
  );
}

class _DetailLine extends StatelessWidget {
  const _DetailLine(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 145,
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        Expanded(child: SelectableText(value.isEmpty ? '—' : value)),
      ],
    ),
  );
}

Widget _filterMenu(
  String label,
  String value,
  List<String> options,
  ValueChanged<String> onChanged,
) => PopupMenuButton<String>(
  onSelected: onChanged,
  itemBuilder: (_) => options
      .map((option) => PopupMenuItem(value: option, child: Text(option)))
      .toList(),
  child: Chip(
    label: Text('$label · $value'),
    avatar: const Icon(Icons.filter_list, size: 17),
  ),
);

bool _matchesDeadline(Object? value, String filter) {
  if (filter == 'All') return true;
  final deadline = _asDate(value);
  if (filter == 'No deadline') return deadline == null;
  if (deadline == null) return false;
  final today = DateUtils.dateOnly(DateTime.now());
  final closingDay = DateUtils.dateOnly(deadline);
  if (filter == 'Expired') return closingDay.isBefore(today);
  if (filter == 'Next 7 days') {
    return !closingDay.isBefore(today) &&
        !closingDay.isAfter(today.add(const Duration(days: 7)));
  }
  if (filter == 'Next 30 days') {
    return !closingDay.isBefore(today) &&
        !closingDay.isAfter(today.add(const Duration(days: 30)));
  }
  return true;
}

bool _isUnknownNationalGeM(Map<String, dynamic> data) {
  final source = '${data['sourceName'] ?? ''}'.toLowerCase();
  return source.contains('gem') &&
      _recordState(data) == null &&
      _recordCity(data) == null;
}

int _discoveryLocationPriority(Map<String, dynamic> data) {
  if (_recordCity(data)?.toLowerCase() == 'jaipur') return 0;
  if (_recordState(data)?.toLowerCase() == 'rajasthan') return 1;
  if (_isUnknownNationalGeM(data)) return 2;
  return 3;
}

int _compareDiscoveryPriority(
  QueryDocumentSnapshot<Map<String, dynamic>> left,
  QueryDocumentSnapshot<Map<String, dynamic>> right,
) {
  final byPlace = _discoveryLocationPriority(left.data())
      .compareTo(_discoveryLocationPriority(right.data()));
  if (byPlace != 0) return byPlace;
  final leftDeadline = _asDate(left.data()['deadlineAt']);
  final rightDeadline = _asDate(right.data()['deadlineAt']);
  if (leftDeadline == null && rightDeadline != null) return 1;
  if (leftDeadline != null && rightDeadline == null) return -1;
  if (leftDeadline != null && rightDeadline != null) {
    final byDeadline = leftDeadline.compareTo(rightDeadline);
    if (byDeadline != 0) return byDeadline;
  }
  return 0;
}

String _displayRecordLocation(Map<String, dynamic> data) {
  final location = _recordLocation(data);
  if (location.isNotEmpty) return location;
  if (_isUnknownNationalGeM(data)) {
    return 'Bid location not specified · national GeM listing';
  }
  return 'Location not specified';
}

Widget _rajasthanFocusChip() => const Tooltip(
  message: 'Jaipur and Rajasthan district records are prioritized. National GeM records without a published location remain visible after located Rajasthan records.',
  child: Chip(
    avatar: Icon(Icons.place_outlined, size: 17),
    label: Text('Jaipur first · Rajasthan districts'),
  ),
);

bool _matchesSearch(Iterable<Object?> fields, String query) {
  final normalized = fields
      .where((value) => value != null)
      .join(' ')
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();
  final tokens = query
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim()
      .split(RegExp(r'\s+'))
      .where((token) => token.isNotEmpty);
  return tokens.every(normalized.contains);
}

String _recordLocation(Map<String, dynamic> data) {
  final saved = _cleanFacetValue(data['location']);
  if (saved.isNotEmpty) return saved;
  return [
    data['city'],
    data['state'],
  ].map(_cleanFacetValue).where((value) => value.isNotEmpty).join(', ');
}

String _cleanFacetValue(Object? value) {
  if (value == null) return '';
  final text = '$value'.trim();
  if (text.isEmpty ||
      text.toLowerCase() == 'null' ||
      text.toLowerCase() == 'undefined') {
    return '';
  }
  return text;
}

String? _recordState(Map<String, dynamic> data) {
  final saved = _cleanFacetValue(data['state']);
  if (saved.isNotEmpty) return saved;
  final location = _recordLocation(data).toLowerCase();
  for (final state in _indiaStates) {
    if (RegExp('\\b${RegExp.escape(state.toLowerCase())}\\b')
        .hasMatch(location)) {
      return state;
    }
  }
  return null;
}

String? _recordCity(Map<String, dynamic> data) {
  final saved = _cleanFacetValue(data['city']);
  if (saved.isNotEmpty) return saved;
  var location = _recordLocation(data);
  if (location.isEmpty) return null;
  for (final state in _indiaStates) {
    location = location.replaceAll(
      RegExp('\\b${RegExp.escape(state)}\\b', caseSensitive: false),
      ' ',
    );
  }
  location = location.replaceAll(
    RegExp(r'\b(all india|pan india|india)\b', caseSensitive: false),
    ' ',
  );
  final parts = location
      .split(RegExp(r'[,|·/]+'))
      .map((part) => part.trim().replaceAll(RegExp(r'\s+'), ' '))
      .where((part) => part.isNotEmpty)
      .toList();
  return parts.isEmpty ? null : parts.first;
}

List<String> _locationValues(Iterable<Map<String, dynamic>> records) =>
    records
        .map(_recordLocation)
        .where((value) => value.isNotEmpty)
        .toSet()
        .toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

List<String> _stateValues(Iterable<Map<String, dynamic>> records) {
  final values = <String>{..._indiaStates};
  for (final data in records) {
    final state = _recordState(data);
    if (state != null && state.isNotEmpty) values.add(state);
  }
  return values.toList()..sort((a, b) => a.compareTo(b));
}

List<String> _cityValues(
  Iterable<Map<String, dynamic>> records, {
  String state = 'All',
}) {
  final values = <String>{};
  for (final data in records) {
    if (state != 'All' &&
        _recordState(data)?.toLowerCase() != state.toLowerCase()) {
      continue;
    }
    final city = _recordCity(data);
    if (city != null && city.isNotEmpty) values.add(city);
  }
  return values.toList()..sort((a, b) {
    if (a.toLowerCase() == 'jaipur') return -1;
    if (b.toLowerCase() == 'jaipur') return 1;
    return a.compareTo(b);
  });
}

bool _matchesLocationFilters(
  Map<String, dynamic> data, {
  required String location,
  required String state,
  required String city,
}) {
  final recordLocation = _recordLocation(data).toLowerCase();
  final recordState = _recordState(data)?.toLowerCase();
  final matchesState =
      state == 'All' ||
      recordState == state.toLowerCase() ||
      (state.toLowerCase() == 'rajasthan' && _isUnknownNationalGeM(data));
  return (location == 'All' || recordLocation == location.toLowerCase()) &&
      matchesState &&
      (city == 'All' || _recordCity(data)?.toLowerCase() == city.toLowerCase());
}

Widget _locationDropdown({
  required BuildContext context,
  required String label,
  required String value,
  required List<String> options,
  required ValueChanged<String> onChanged,
}) {
  final choices = ['All', ...options.where((option) => option != 'All')];
  final selected = choices.contains(value) ? value : 'All';
  return Container(
    width: 150,
    height: 42,
    padding: const EdgeInsets.symmetric(horizontal: 10),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<String>(
        value: selected,
        isExpanded: true,
        menuMaxHeight: 420,
        icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
        style: TextStyle(
          fontSize: 13,
          color: Theme.of(context).colorScheme.onSurface,
        ),
        selectedItemBuilder: (context) => choices
            .map(
              (option) => Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '$label · ${option == 'All' ? 'All' : option}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            )
            .toList(),
        items: choices
            .map(
              (option) => DropdownMenuItem(
                value: option,
                child: Text(
                  option == 'All' ? 'All $label' : option,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            )
            .toList(),
        onChanged: (next) {
          if (next != null) onChanged(next);
        },
      ),
    ),
  );
}

Future<void> _openDrive(String link) async {
  final uri = Uri.tryParse(link);
  if (uri == null ||
      uri.scheme != 'https' ||
      !{
        'drive.google.com',
        'docs.google.com',
      }.contains(uri.host.toLowerCase())) {
    throw StateError('This is not a Google Drive or Google Docs HTTPS link.');
  }
  await _openWebLink(link);
}

Future<void> _openWebLink(String link) async {
  final uri = Uri.tryParse(link);
  if (uri == null || uri.scheme != 'https')
    throw StateError('Only secure HTTPS links can be opened.');
  final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!opened) throw StateError('The link could not be opened.');
}

String _header(String input) =>
    input.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

String _leadKey(Map<String, dynamic> data) {
  final name = '${data['organizationName'] ?? ''}'
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), ' ');
  final location = '${data['location'] ?? ''}'.trim().toLowerCase().replaceAll(
    RegExp(r'\s+'),
    ' ',
  );
  final website = '${data['website'] ?? ''}'.trim().toLowerCase();
  if (website.isNotEmpty) {
    final uri = Uri.tryParse(
      website.startsWith('http') ? website : 'https://$website',
    );
    if (uri != null && uri.host.isNotEmpty)
      return 'domain:${uri.host.replaceFirst(RegExp(r'^www\.'), '')}';
  }
  return 'name:$name|$location';
}

DateTime? _asDate(Object? value) => switch (value) {
  Timestamp timestamp => timestamp.toDate(),
  DateTime date => date,
  String text => DateTime.tryParse(text),
  _ => null,
};

String _dateKey(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

String _formattedTime(Object? value) {
  final date = _asDate(value);
  return date == null
      ? 'Time pending'
      : '${_dateKey(date)} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
}

// The source URL remains evidence; it is never fetched by the mobile client.
