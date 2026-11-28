import 'package:appwrite/appwrite.dart';
import '../../../widgets/vehicle_image_view.dart';
import 'package:country_code_picker/country_code_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:parc_oto/serializables/conducteur/conducteur.dart';
import 'package:parc_oto/serializables/vehicle/vehicle.dart';
import 'package:parc_oto/serializables/vehicle/document_vehicle.dart';
import 'package:parc_oto/serializables/vehicle/state.dart';
import 'package:parc_oto/serializables/reparation/reparation.dart';
import 'package:parc_oto/serializables/reparation/fiche_reception.dart';
import 'package:parc_oto/providers/client_database.dart';
import 'package:parc_oto/providers/driver_provider.dart';
import 'package:parc_oto/providers/vehicle_provider.dart';
import 'package:parc_oto/providers/repair_provider.dart';
import 'package:parc_oto/theme.dart';
import 'package:provider/provider.dart';

import '../../../core/business/fleet_dashboard_status.dart';
import '../../../core/services/parking_services.dart';
import '../../../domain/parking/parking_models.dart';
import '../../../core/services/vehicle_make_service.dart';
import '../../../screens/entreprise/entreprise.dart';
import '../../../utilities/vehicle_detail_formatters.dart';
import '../../../utilities/vehicle_util.dart';
import '../../../ui/design_system/parcoto_tokens.dart';
import 'vehicle_overview_dashboard.dart';

class _VehicleParkingSnapshot {
  final bool moduleAvailable;
  final VehicleParkingAssignment? assignment;
  final ParkingSpace? space;
  final ParkingZone? zone;
  final ParkingLot? lot;
  final ParkingSite? site;

  const _VehicleParkingSnapshot({
    required this.moduleAvailable,
    this.assignment,
    this.space,
    this.zone,
    this.lot,
    this.site,
  });
}

class VehicleDetailsPage extends StatefulWidget {
  final Vehicle vehicle;
  final VoidCallback? onEdit;
  final VoidCallback? onBack;
  final void Function(String parkingLotId, String parkingSpaceId)? onOpenParking;
  const VehicleDetailsPage({
    super.key,
    required this.vehicle,
    this.onEdit,
    this.onBack,
    this.onOpenParking,
  });
  @override
  State<VehicleDetailsPage> createState() => _VehicleDetailsPageState();
}

class _VehicleDetailsPageState extends State<VehicleDetailsPage> {
  bool _requestedDocuments = false;
  bool _requestedMaintenance = false;
  bool _loadingMaintenance = false;
  bool _requestedHistory = false;
  bool _loadingHistory = false;
  bool _historyLoadFailed = false;
  bool _requestedDrivers = false;
  bool _loadingDrivers = false;
  bool _driversLoadFailed = false;
  bool _maintenanceLoadFailed = false;
  bool _documentsLoadFailed = false;
  bool _makeCatalogRequested = false;
  List<Etat> _vehicleStates = [];
  List<FicheReception> _receptionSheets = [];
  int _selectedSectionIndex = 0;
  int _vehicleLoadGeneration = 0;
  final ScrollController _contentScrollController = ScrollController();
  Future<_VehicleParkingSnapshot>? _parkingFuture;
  final GlobalKey _vehicleIdentityHeaderKey = GlobalKey();
  Vehicle get v => widget.vehicle;
  bool _matchesVehicleDocument(DocumentVehicle document) {
    final linkedVehicleId = document.vehicle?.trim();
    return linkedVehicleId == v.id ||
        VehicleDetailFormatters.sameRegistration(
          document.vehiclemat,
          v.matricule,
        );
  }

  @override
  void initState() {
    super.initState();
    ParkingServices.active.addListener(_onParkingServicesChanged);
    _parkingFuture = _loadParkingSnapshot();
  }

  void _onParkingServicesChanged() {
    if (!mounted) return;
    setState(() => _parkingFuture = _loadParkingSnapshot());
  }

  Future<_VehicleParkingSnapshot> _loadParkingSnapshot() async {
    final services = ParkingServices.active.value;
    if (services == null || kIsWeb) {
      return const _VehicleParkingSnapshot(moduleAvailable: false);
    }

    final assignment = await services.local.getCurrentAssignment(v.id);
    if (assignment == null) {
      return const _VehicleParkingSnapshot(moduleAvailable: true);
    }

    final space = await services.local.getSpace(assignment.parkingSpaceId);
    if (space == null) {
      return _VehicleParkingSnapshot(
        moduleAvailable: true,
        assignment: assignment,
      );
    }
    final zone = await services.local.getZone(space.parkingZoneId);
    if (zone == null) {
      return _VehicleParkingSnapshot(
        moduleAvailable: true,
        assignment: assignment,
        space: space,
      );
    }
    final lot = await services.local.getParkingLot(zone.parkingLotId);
    final site = lot == null ? null : await services.local.getSite(lot.siteId);
    return _VehicleParkingSnapshot(
      moduleAvailable: true,
      assignment: assignment,
      space: space,
      zone: zone,
      lot: lot,
      site: site,
    );
  }

  void _refreshParkingSnapshot() {
    setState(() => _parkingFuture = _loadParkingSnapshot());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadDocuments();
    _loadVehicleMakeCatalog();
    _loadHistory();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadDrivers();
    });
  }

  @override
  void didUpdateWidget(covariant VehicleDetailsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.vehicle.id == widget.vehicle.id) return;

    _vehicleLoadGeneration++;
    _selectedSectionIndex = 0;
    _requestedDocuments = false;
    _requestedMaintenance = false;
    _loadingMaintenance = false;
    _requestedHistory = false;
    _loadingHistory = false;
    _historyLoadFailed = false;
    _requestedDrivers = false;
    _loadingDrivers = false;
    _driversLoadFailed = false;
    _maintenanceLoadFailed = false;
    _documentsLoadFailed = false;
    _vehicleStates = [];
    _receptionSheets = [];
    _parkingFuture = _loadParkingSnapshot();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_contentScrollController.hasClients) {
        _contentScrollController.jumpTo(0);
      }
      _loadDocuments();
      _loadHistory();
      _loadDrivers();
    });
  }

  Future<void> _loadDocuments({bool force = false}) async {
    if (_requestedDocuments && !force) return;
    _requestedDocuments = true;
    _documentsLoadFailed = false;

    try {
      final provider = context.read<VehicleProvider>();
      if (VehicleProvider.downloadingDocuments) {
        await _waitForLoading(
          () => VehicleProvider.downloadingDocuments,
          'documents',
        );
      }
      if (!mounted) return;

      if (force || !VehicleProvider.downloadedDocuments) {
        await provider.refreshDocuments();
      }
      if (!mounted) return;

      final failed = !VehicleProvider.downloadedDocuments &&
          !VehicleProvider.downloadingDocuments;
      setState(() => _documentsLoadFailed = failed);
      if (failed) _requestedDocuments = false;
    } catch (error) {
      if (!mounted) return;
      debugPrint('[Vehicle details] documents load failed: $error');
      setState(() => _documentsLoadFailed = true);
      _requestedDocuments = false;
    }
  }

  Future<void> _loadVehicleMakeCatalog() async {
    if (_makeCatalogRequested) return;
    _makeCatalogRequested = true;
    try {
      await VehicleMakeService.load();
      if (mounted) setState(() {});
    } catch (error) {
      // The local legacy catalogue remains available as a display fallback.
      debugPrint('[Vehicle details] make catalogue unavailable: $error');
    }
  }

  Future<void> _waitForLoading(
    bool Function() isLoading,
    String resource,
  ) async {
    for (var attempt = 0; attempt < 200 && isLoading(); attempt++) {
      await Future.delayed(const Duration(milliseconds: 50));
      if (!mounted) return;
    }
    if (isLoading()) {
      throw StateError('Timed out while waiting for $resource to load.');
    }
  }

  void _ensureSectionDataLoaded(int index) {
    switch (index) {
      case 0:
        _loadDocuments();
        _loadHistory();
        _loadDrivers();
        break;
      case 3:
        _loadDrivers();
        break;
      case 5:
        _loadDocuments();
        break;
      case 6:
        _loadMaintenance();
        break;
      case 7:
        _loadHistory();
        break;
      case 8:
        break;
    }
  }

  String val(String? s) =>
      s == null || s.trim().isEmpty ? 'vehicle_not_provided'.tr() : s.trim();
  String n(num? x, [String suffix = '']) => x == null
      ? 'vehicle_not_provided'.tr()
      : '${VehicleDetailFormatters.formatNumber(x)}$suffix';

  String? _countryName(String? rawCode) {
    final code = rawCode?.trim() ?? '';
    if (code.isEmpty) return null;

    try {
      final country = CountryCode.fromCountryCode(code.toUpperCase());
      final localizedName = country.localize(context).name?.trim();
      if (localizedName != null && localizedName.isNotEmpty) {
        return localizedName;
      }
    } catch (error) {
      debugPrint('[Vehicle details] country code "$code" could not be resolved: $error');
    }

    return code.toUpperCase();
  }

  String? _wilayaName(int? code) => VehicleDetailFormatters.wilayaName(
        code,
        languageCode: context.locale.languageCode,
      );

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppTheme>();
    final accent = FluentTheme.of(context).accentColor;
    final makeName = VehicleMakeService.nameFor(
      VehicleMakeService.canonicalId(v.marque),
    );
    final model = [
      makeName,
      v.type?.trim() ?? '',
    ].where((value) => value.isNotEmpty).join(' ');
    final compact =
        MediaQuery.sizeOf(context).width < ParcotoTokens.tabletBreakpoint;
    final title = model.isEmpty ? 'vehicle_details_title'.tr() : model;

    if (compact) {
      // One continuous mobile scroll surface: the identity header scrolls away,
      // while section navigation stays pinned and remains reachable.
      return Container(
        color: app.backGroundColor,
        child: CustomScrollView(
          controller: _contentScrollController,
          slivers: [
            SliverToBoxAdapter(
              child: KeyedSubtree(
                key: _vehicleIdentityHeaderKey,
                child: _header(accent, title),
              ),
            ),
            SliverPersistentHeader(
              pinned: true,
              delegate: _VehicleSectionNavigationDelegate(
                height: 64,
                child: _buildSectionNavigation(compact: true),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
              sliver: SliverToBoxAdapter(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1800),
                    child: _content(accent),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      color: app.backGroundColor,
      child: Column(
        children: [
          _header(accent, title),
          _buildSectionNavigation(compact: false),
          Expanded(
            child: SingleChildScrollView(
              controller: _contentScrollController,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1800),
                  child: _content(accent),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _selectSection(int index) {
    if (index == _selectedSectionIndex) return;
    setState(() => _selectedSectionIndex = index);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_contentScrollController.hasClients) return;
      final compact =
          MediaQuery.sizeOf(context).width < ParcotoTokens.tabletBreakpoint;
      if (!compact) {
        _contentScrollController.jumpTo(0);
        return;
      }
      final headerHeight =
          _vehicleIdentityHeaderKey.currentContext?.size?.height ?? 0.0;
      final target = headerHeight
          .clamp(0.0, _contentScrollController.position.maxScrollExtent)
          .toDouble();
      _contentScrollController.jumpTo(target);
    });
    _ensureSectionDataLoaded(index);
  }

  Widget _buildSectionNavigation({
    required bool compact,
  }) {
    final sections = <({String label, IconData icon})>[
      (label: 'vehicle_details_overview'.tr(), icon: FluentIcons.view_dashboard),
      (label: 'vehicle_details_identification'.tr(), icon: FluentIcons.info),
      (label: 'vehicle_details_characteristics'.tr(), icon: FluentIcons.settings),
      (label: 'vehicle_details_assignment'.tr(), icon: FluentIcons.account_management),
      (label: 'vehicle_details_location'.tr(), icon: FluentIcons.car),
      (label: 'documents'.tr(), icon: FluentIcons.document_set),
      (label: 'vehicle_details_maintenance'.tr(), icon: FluentIcons.repair),
      (label: 'vehicle_details_history'.tr(), icon: FluentIcons.document),
      (label: 'vehicle_details_acquisition'.tr(), icon: FluentIcons.shopping_cart),
    ];
    final accent = FluentTheme.of(context).accentColor;

    Widget sectionItem(int index, {double minWidth = 94}) {
      final section = sections[index];
      final selected = _selectedSectionIndex == index;
      final horizontalInset = compact ? 6.0 : minWidth == 0 ? 4.0 : 15.0;
      final label = compact
          ? switch (index) {
              0 => 'Vue gén.',
              1 => 'Ident.',
              2 => 'Tech.',
              3 => 'Affect.',
              4 => 'Lieu',
              5 => 'Docs',
              6 => 'Maint.',
              7 => 'Hist.',
              8 => 'Achat',
              _ => section.label,
            }
          : switch (index) {
              0 => 'Aperçu',
              1 => 'Ident.',
              2 => 'Technique',
              3 => 'Affect.',
              4 => 'Localisation',
              5 => 'Documents',
              6 => 'Maintenance',
              7 => 'Historique',
              8 => 'Acquisition',
              _ => section.label,
            };
      return Tooltip(
        message: section.label,
        child: GestureDetector(
          key: ValueKey('vehicle-section-$index'),
          behavior: HitTestBehavior.opaque,
          onTap: () => _selectSection(index),
          child: Container(
            constraints: BoxConstraints(minWidth: minWidth),
            padding: EdgeInsets.fromLTRB(
              horizontalInset,
              8,
              horizontalInset,
              6,
            ),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: selected ? accent : Colors.transparent,
                  width: 2.5,
                ),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  section.icon,
                  size: compact ? 18 : 20,
                  color: selected ? accent : Colors.grey[100],
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected ? accent : Colors.grey[100],
                    fontSize: compact ? 10 : 10.5,
                    fontWeight:
                        selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final distributeDesktopTabs =
            !compact && constraints.maxWidth >= sections.length * 72;
        return Container(
          constraints: const BoxConstraints(minHeight: 64),
          width: double.infinity,
          decoration: BoxDecoration(
            color: FluentTheme.of(context).micaBackgroundColor,
            border: Border(bottom: BorderSide(color: Colors.grey[30])),
          ),
          child: compact
              ? Row(
                  children: [
                    if (widget.onBack != null)
                      Tooltip(
                        message: 'Retour à la vue d’ensemble du parc',
                        child: IconButton(
                          icon: const Icon(FluentIcons.back, size: 18),
                          onPressed: widget.onBack,
                        ),
                      ),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (var index = 0;
                                index < sections.length;
                                index++)
                              sectionItem(index, minWidth: 76),
                          ],
                        ),
                      ),
                    ),
                  ],
                )
              : distributeDesktopTabs
                  ? Row(
                      children: [
                        for (var index = 0; index < sections.length; index++)
                          Expanded(child: sectionItem(index, minWidth: 0)),
                      ],
                    )
                  : SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (var index = 0; index < sections.length; index++)
                            sectionItem(index, minWidth: 78),
                        ],
                      ),
                    ),
        );
      },
    );
  }

  Widget _header(Color accent, String model) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < ParcotoTokens.mobileBreakpoint;
        // Model year and the legacy usage year have different meanings.
        // Keep the header aligned with the Characteristics section.
        final versionParts = [
          if (v.trim?.trim().isNotEmpty == true) v.trim!.trim(),
          v.modelYear?.toString() ?? '',
        ].where((value) => value.isNotEmpty).toList(growable: false);
        final version = versionParts.join(' • ');
        final transmission = v.transmission?.trim().isNotEmpty == true
            ? v.transmission!.trim()
            : v.gearbox?.trim() ?? '';
        final metadata = <String>[
          if (v.fleetNumber?.trim().isNotEmpty == true)
            'N° parc : ${v.fleetNumber!.trim()}',
          if (v.numeroSerie?.trim().isNotEmpty == true)
            'VIN : ${v.numeroSerie!.trim()}',
        ];

        final identity = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Flexible(
                  fit: FlexFit.loose,
                  child: Text(
                    model.isEmpty ? 'vehicle_details_model_missing'.tr() : model,
                    maxLines: compact ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compact ? 21 : 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.25,
                    ),
                  ),
                ),
                if (v.etatactuel != null) ...[
                  const SizedBox(width: 10),
                  _chip(
                    _vehicleOperationalLabel(),
                    _vehicleStatusColor(v.etatactuel, accent),
                  ),
                ],
              ],
            ),
            if (version.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(
                version,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Colors.grey[100], fontSize: 12),
              ),
            ],
            const SizedBox(height: 7),
            Text(
              v.matricule,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: compact ? 22 : 25,
                fontWeight: FontWeight.w800,
                letterSpacing: .2,
              ),
            ),
            if (metadata.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                metadata.join('   •   '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.grey[100],
                  fontSize: 10.5,
                  height: 1.25,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 7,
              runSpacing: 6,
              children: [
                _chip(v.service ? 'Véhicule de fonction' : 'Flotte', accent),
                if (v.energie?.trim().isNotEmpty == true)
                  _chip(v.energie!.trim(), accent),
                if (transmission.isNotEmpty) _chip(transmission, accent),
              ],
            ),
          ],
        );

        final actions = Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (widget.onBack != null && !compact)
              Button(
                onPressed: widget.onBack,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(FluentIcons.back, size: 13),
                    const SizedBox(width: 7),
                    Text('vehicle_details_back_to_fleet'.tr()),
                  ],
                ),
              ),
            if (widget.onEdit != null)
              FilledButton(
                onPressed: widget.onEdit,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(FluentIcons.edit, size: 14),
                    const SizedBox(width: 7),
                    Text('mod'.tr()),
                  ],
                ),
              ),
          ],
        );

        return Container(
          padding: EdgeInsets.fromLTRB(
            compact ? 12 : 16,
            compact ? 10 : 12,
            compact ? 12 : 16,
            compact ? 12 : 12,
          ),
          decoration: BoxDecoration(
            color: FluentTheme.of(context).micaBackgroundColor,
            border: Border(bottom: BorderSide(color: Colors.grey[30])),
          ),
          child: compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _vehicleAvatar(accent, compact: true),
                    const SizedBox(height: 12),
                    identity,
                    const SizedBox(height: 10),
                    actions,
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _vehicleAvatar(accent, compact: false),
                    const SizedBox(width: 16),
                    Expanded(child: identity),
                    if (widget.onEdit != null || widget.onBack != null) ...[
                      const SizedBox(width: 14),
                      actions,
                    ],
                  ],
                ),
        );
      },
    );
  }

  Widget _vehicleAvatar(Color accent, {required bool compact}) {
    // Match the reference layout: a clear vehicle thumbnail beside the identity.
    final width = compact ? double.infinity : 198.0;
    final height = compact ? 160.0 : 150.0;

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: .10),
          border: Border.all(color: accent.withValues(alpha: .12)),
          borderRadius: BorderRadius.circular(14),
        ),
        child: VehicleImageView(
          fileId: v.imageFileId,
          imageUrl: v.imageUrl,
          fit: BoxFit.contain,
          width: width,
          height: height,
          placeholder: Icon(FluentIcons.car, size: 36, color: accent),
        ),
      ),
    );
  }

  String _date(Object? value) {
    if (value == null) return 'vehicle_not_provided'.tr();
    final date =
        value is DateTime ? value : DateTime.tryParse(value.toString());
    if (date == null) return value.toString();
    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');
    return '$day/$month/${date.year}';
  }

  String _vehicleOperationalLabel() {
    if (v.etatactuel == null) return 'État non renseigné';
    switch (FleetDashboardStatusMapper.fromLegacyCode(v.etatactuel)) {
      case FleetDashboardStatus.available:
        return 'En service';
      case FleetDashboardStatus.onMission:
        return 'En mission';
      case FleetDashboardStatus.workshop:
        return 'En maintenance';
      case FleetDashboardStatus.broken:
        return 'Immobilisé';
      case FleetDashboardStatus.reformed:
        return 'Réformé';
      case FleetDashboardStatus.other:
        return v.etatactuel == null
            ? 'État non renseigné'
            : VehiclesUtilities.getEtatName(v.etatactuel!).tr();
    }
  }

  Color _vehicleStatusColor(int? status, Color fallback) {
    switch (status) {
      case 0:
      case 5:
        return Colors.green;
      case 1:
      case 6:
        return Colors.red;
      case 2:
      case 7:
        return Colors.orange;
      case 3:
      case 8:
        return Colors.blue;
      case 4:
        return Colors.grey;
      default:
        return fallback;
    }
  }

  Widget _chip(String text, Color accent) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: .10),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(text,
            style: TextStyle(
                color: accent, fontSize: 11, fontWeight: FontWeight.w600)),
      );

  Future<void> _loadDrivers({bool force = false}) async {
    if (_loadingDrivers || (_requestedDrivers && !force)) return;
    _requestedDrivers = true;
    _loadingDrivers = true;
    _driversLoadFailed = false;
    final generation = _vehicleLoadGeneration;
    setState(() {});

    try {
      final provider = context.read<DriverProvider>();
      if (DriverProvider.downloadingConducteurs) {
        await _waitForLoading(
          () => DriverProvider.downloadingConducteurs,
          'drivers',
        );
      }
      if (!mounted || generation != _vehicleLoadGeneration) return;

      if (!DriverProvider.downloadedConducteurs) {
        await provider.refreshConducteurs();
      }
      if (!mounted || generation != _vehicleLoadGeneration) return;
      if (!DriverProvider.downloadedConducteurs) {
        throw StateError('Drivers could not be loaded for the active company.');
      }

      setState(() {
        _loadingDrivers = false;
        _driversLoadFailed = false;
      });
    } catch (error) {
      if (!mounted || generation != _vehicleLoadGeneration) return;
      debugPrint('[Vehicle details] driver lookup failed: $error');
      setState(() {
        _loadingDrivers = false;
        _driversLoadFailed = true;
      });
      _requestedDrivers = false;
    }
  }

  String? _resolveOrganisationLabel(
    String? rawValue,
    String Function(String?) resolver,
  ) {
    final raw = rawValue?.trim() ?? '';
    if (raw.isEmpty) return null;

    final activeCompanyId = DatabaseGetter.activeCompanyId;
    final companyProfile = MyEntrepriseState.p;
    if (activeCompanyId == null ||
        companyProfile == null ||
        companyProfile.id != activeCompanyId) {
      return raw;
    }

    try {
      final resolved = resolver(raw).trim();
      return resolved.isNotEmpty ? resolved : raw;
    } catch (error) {
      // Company parameters can be unavailable during initial tenant bootstrap.
      debugPrint('[Vehicle details] organisation label resolution failed: $error');
      return raw;
    }
  }

  List<Conducteur> _driversMatchingVehicleRegistration() {
    if (VehicleDetailFormatters.normalizeRegistration(
      v.matriculeConducteur,
    ).isEmpty) {
      return const [];
    }

    return DriverProvider.conducteurs.values
        .where(
          (driver) => VehicleDetailFormatters.sameRegistration(
            driver.matricule,
            v.matriculeConducteur,
          ),
        )
        .toList(growable: false);
  }

  Widget _assignmentSection(Color accent) {
    final driverRegistration = v.matriculeConducteur?.trim() ?? '';
    final matchingDrivers = _driversMatchingVehicleRegistration();

    return _section(
      'vehicle_assignment_title'.tr(),
      'vehicle_assignment_description'.tr(),
      [
        _panel('vehicle_details_assigned_driver'.tr(), FluentIcons.people, accent, [
          if (driverRegistration.isEmpty)
            _emptyInline('vehicle_assignment_no_driver_registration'.tr())
          else ...[
            _statusValue('vehicle_assignment_registration_label'.tr(), driverRegistration, accent),
            const SizedBox(height: 10),
            if (_loadingDrivers && matchingDrivers.isEmpty)
              const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: ProgressRing(),
                ),
              )
            else if (_driversLoadFailed)
              _retryNotice(
                'vehicle_assignment_verify_failed'.tr(),
                () => _loadDrivers(force: true),
              )
            else if (!DriverProvider.downloadedConducteurs)
              _emptyInline('vehicle_assignment_driver_directory_unavailable'.tr())
            else if (matchingDrivers.length == 1) ...[
              if (matchingDrivers.single.getName().trim().isNotEmpty)
                _statusValue(
                  'chauffeur'.tr(),
                  matchingDrivers.single.getName().trim(),
                  accent,
                )
              else
                _emptyInline(
                  'vehicle_assignment_driver_name_missing'.tr(),
                ),
              const SizedBox(height: 8),
              _statusValue(
                'vehicle_assignment_driver_status'.tr(),
                DriverProvider.getEtat(matchingDrivers.single.etat).tr(),
                accent,
              ),
            ]
            else if (matchingDrivers.isEmpty)
              _emptyInline(
                'vehicle_assignment_no_match'.tr() +
                    'vehicle_assignment_historical_note'.tr(),
              )
            else
              _emptyInline(
                'vehicle_assignment_multiple_matches'.tr() +
                    'vehicle_assignment_ambiguous_name_hidden'.tr(),
              ),
          ],
        ]),
        _group('vehicle_assignment_organization_group'.tr(), [
          _field(
            'appartenance'.tr(),
            _resolveOrganisationLabel(
              v.appartenance,
              VehiclesUtilities.getAppartenance,
            ),
          ),
          _field(
            'filiale'.tr(),
            _resolveOrganisationLabel(
              v.filliale,
              VehiclesUtilities.getAppartenance,
            ),
          ),
          _field(
            'vehicle_field_direction'.tr(),
            _resolveOrganisationLabel(
              v.direction,
              VehiclesUtilities.getDirection,
            ),
          ),
          _field(
            'departement'.tr(),
            _resolveOrganisationLabel(
              v.departement,
              VehiclesUtilities.getDepartment,
            ),
          ),
          _field(
            'vehicle_field_perimeter'.tr(),
            VehiclesUtilities.getPerimetre(v.perimetre).tr(),
          ),
          _field(
            'vehicle_assignment_driver_belonging_legacy'.tr(),
            _resolveOrganisationLabel(
              v.appartenanceconducteur,
              VehiclesUtilities.getAppartenance,
            ),
          ),
        ]),
        _group('vehicle_details_status_usage'.tr(), [
          _field(
            'vehicle_details_operational_status'.tr(),
            v.etatactuel == null
                ? null
                : VehiclesUtilities.getEtatName(v.etatactuel!).tr(),
          ),
          _field(
            'vehicle_field_usage_type'.tr(),
            v.service
                ? 'vehicle_service_use'.tr()
                : 'vehicle_function_use'.tr(),
          ),
        ]),
      ],
    );
  }

  Future<void> _loadHistory() async {
    if (_requestedHistory || _loadingHistory) return;
    _requestedHistory = true;
    _loadingHistory = true;
    _historyLoadFailed = false;
    final generation = _vehicleLoadGeneration;
    final vehicleId = v.id;
    final registration = v.matricule.trim();
    setState(() {});

    try {
      final provider = context.read<VehicleProvider>();
      if (VehicleProvider.downloadingStates) {
        await _waitForLoading(
          () => VehicleProvider.downloadingStates,
          'vehicle history',
        );
      }
      if (!mounted || generation != _vehicleLoadGeneration) return;

      if (!VehicleProvider.downloadedStates) {
        await provider.refreshStates();
      }
      if (!mounted || generation != _vehicleLoadGeneration) return;
      if (!VehicleProvider.downloadedStates) {
        throw StateError('Vehicle history could not be loaded from Appwrite.');
      }

      final states = VehicleProvider.etats.values.where((state) =>
          state.vehicle == vehicleId ||
          VehicleDetailFormatters.sameRegistration(
            state.vehicleMat,
            registration,
          )).toList()
        ..sort((a, b) {
          final aDate = a.date ?? a.updatedAt ?? a.createdAt;
          final bDate = b.date ?? b.updatedAt ?? b.createdAt;
          if (aDate == null && bDate == null) return 0;
          if (aDate == null) return 1;
          if (bDate == null) return -1;
          return bDate.compareTo(aDate);
        });

      if (!mounted || generation != _vehicleLoadGeneration) return;
      setState(() {
        _vehicleStates = states;
        _loadingHistory = false;
        _historyLoadFailed = false;
      });
    } catch (error) {
      if (!mounted || generation != _vehicleLoadGeneration) return;
      debugPrint('[Vehicle details] history load failed: $error');
      setState(() {
        _loadingHistory = false;
        _historyLoadFailed = true;
      });
      _requestedHistory = false;
    }
  }

  Future<void> _loadMaintenance() async {
    if (_requestedMaintenance || _loadingMaintenance) return;
    _requestedMaintenance = true;
    _loadingMaintenance = true;
    _maintenanceLoadFailed = false;
    final generation = _vehicleLoadGeneration;
    final registration = v.matricule.trim();
    setState(() {});

    try {
      // Reuse the dashboard-owned provider instead of creating an unmanaged
      // ChangeNotifier instance for this page.
      final repairProvider = context.read<RepairProvider>();
      if (RepairProvider.downloadingReparations) {
        await _waitForLoading(
          () => RepairProvider.downloadingReparations,
          'repair orders',
        );
      }
      if (!mounted || generation != _vehicleLoadGeneration) return;

      if (!RepairProvider.downloadedReparations) {
        await repairProvider.refreshReparations();
      }
      if (!mounted || generation != _vehicleLoadGeneration) return;

      await RepairProvider.downloadFicheReparations();
      if (!mounted || generation != _vehicleLoadGeneration) return;

      final sheets = RepairProvider.repPerVeh.entries
          .where((entry) =>
              entry.key == v.id ||
              VehicleDetailFormatters.sameRegistration(
                entry.key,
                registration,
              ))
          .expand((entry) => entry.value)
          .toList()
        ..sort((a, b) => b.dateEntre.compareTo(a.dateEntre));

      final couldNotVerify = !RepairProvider.downloadedReparations &&
          RepairProvider.reparations.isEmpty &&
          !RepairProvider.receptionSheetsVerified &&
          sheets.isEmpty;
      if (couldNotVerify) {
        throw StateError('Maintenance data could not be verified.');
      }

      setState(() {
        _receptionSheets = sheets;
        _loadingMaintenance = false;
        _maintenanceLoadFailed = false;
      });
    } catch (error) {
      if (!mounted || generation != _vehicleLoadGeneration) return;
      debugPrint('[Vehicle details] maintenance load failed: $error');
      setState(() {
        _loadingMaintenance = false;
        _maintenanceLoadFailed = true;
      });
      _requestedMaintenance = false;
    }
  }

  Widget _content(Color accent) {
    switch (_selectedSectionIndex) {
      case 0:
        return _overview(accent);
      case 1:
        return _section(
          'vehicle_details_identification'.tr(),
          'vehicle_algerian_homologation_description'.tr(),
          [
            _group('vehicle_identification_group'.tr(), [
              _field('vehicle_field_primary_registration'.tr(), v.matricule),
              _field('vehicle_field_registration_country'.tr(), _countryName(v.pays)),
              _field(
                'vehicle_field_foreign_registration'.tr(),
                v.matriculeEtrang ? 'oui'.tr() : 'non'.tr(),
              ),
              _field(
                'vehicle_field_previous_registrations'.tr(),
                v.matriculePrec?.join(', '),
              ),
            ]),
            _group('vehicle_registration_document_group'.tr(), [
              _field('vehicle_field_recorded_date'.tr(), _date(v.date)),
              _field('vehicle_field_document_reference'.tr(), v.numero),
              _field(
                'vehicle_field_receipt_amount'.tr(),
                v.quittance == null
                    ? null
                    : VehicleDetailFormatters.formatNumber(v.quittance!),
              ),
            ]),
            _group('vehicle_algerian_homologation_group'.tr(), [
              _field(
                'vehicle_field_legacy_usage_year'.tr(),
                v.anneeUtil?.toString(),
              ),
              _field(
                'vehicle_field_administrative_genre'.tr(),
                VehicleDetailFormatters.genreLabel(v.genre)?.tr(),
              ),
              _field(
                'vehicle_field_fiscal_power'.tr(),
                v.puissance == null ? null : '${v.puissance} CV',
              ),
            ]),
            _group('vehicle_administrative_address_group'.tr(), [
              _field('vehicle_field_wilaya'.tr(), _wilayaName(v.wilaya)),
              _field('daira'.tr(), v.daira),
              _field('commune'.tr(), v.commune),
              _field('adresse'.tr(), v.adresse),
            ]),
            _group('vehicle_registration_holder_group'.tr(), [
              _field('nom'.tr(), v.nom),
              _field('prenom'.tr(), v.prenom),
              _field('profession'.tr(), v.profession),
            ]),
          ],
        );
      case 2:
        return _section(
          'vehicle_characteristics_title'.tr(),
          'vehicle_characteristics_description'.tr(),
          [
            _group('vehicle_characteristics_identity_group'.tr(), [
              _field(
                'marque'.tr(),
                VehicleMakeService.nameFor(
                  VehicleMakeService.canonicalId(v.marque),
                ),
              ),
              _field('vehicle_field_model_type'.tr(), v.type),
              _field('vehicle_field_trim'.tr(), v.trim),
              _field('vehicle_field_model_year'.tr(), v.modelYear?.toString()),
              _field('vehicle_field_vin'.tr(), v.numeroSerie),
              _field('vehicle_field_body_type'.tr(), v.carrosserie),
              _field(
                'vehicle_field_paint_color'.tr(),
                VehicleDetailFormatters.paintLabel(
                  v.color,
                  languageCode: context.locale.languageCode,
                ),
              ),
            ]),
            _group('vehicle_characteristics_engine_group'.tr(), [
              _field('energie'.tr(), v.energie),
              _field(
                'vehicle_field_engine_displacement'.tr(),
                v.engineDisplacement == null
                    ? null
                    : '${VehicleDetailFormatters.formatNumber(v.engineDisplacement!)} cm³',
              ),
              _field(
                'vehicle_field_engine_power_hp'.tr(),
                v.enginePowerHp == null ? null : '${v.enginePowerHp} ch',
              ),
              _field(
                'vehicle_field_engine_power_kw'.tr(),
                v.enginePowerKw == null ? null : '${v.enginePowerKw} kW',
              ),
              _field('vehicle_field_engine_code'.tr(), v.engineCode),
            ]),
            _group('vehicle_characteristics_transmission_group'.tr(), [
              _field('vehicle_field_transmission'.tr(), v.transmission),
              _field('vehicle_field_gearbox'.tr(), v.gearbox),
              _field('vehicle_field_drive_type'.tr(), v.driveType),
            ]),
            _group('vehicle_characteristics_dimensions_group'.tr(), [
              _field('vehicle_field_door_count'.tr(), v.doors?.toString()),
              _field('vehicle_field_seating_capacity'.tr(), v.placesAssises?.toString()),
              _field(
                'vehicle_field_total_weight'.tr(),
                v.poidsTotal == null ? null : '${v.poidsTotal} kg',
              ),
              _field(
                'vehicle_field_payload'.tr(),
                v.charegeUtile == null ? null : '${v.charegeUtile} kg',
              ),
              _field(
                'vehicle_field_length'.tr(),
                v.lengthMm == null ? null : '${v.lengthMm} mm',
              ),
              _field(
                'vehicle_field_width'.tr(),
                v.widthMm == null ? null : '${v.widthMm} mm',
              ),
              _field(
                'vehicle_field_height'.tr(),
                v.heightMm == null ? null : '${v.heightMm} mm',
              ),
              _field(
                'vehicle_field_heavy_vehicle_legacy'.tr(),
                v.lourd ? 'oui'.tr() : null,
              ),
            ]),
          ],
        );
      case 3:
        return _assignmentSection(accent);
      case 4:
        return _gpsParkingSection(accent);
      case 5:
        return _documentsSection(accent);
      case 6:
        return _maintenanceSection(accent);
      case 7:
        return _historySection(accent);
      case 8:
        return _section(
          'vehicle_acquisition_title'.tr(),
          'vehicle_acquisition_description'.tr(),
          [
            _group('vehicle_details_acquisition'.tr(), [
              _field('vehicle_acquisition_mode'.tr(), v.acquisitionType),
              _field('date'.tr(), _date(v.acquisitionDate)),
              _field(
                'vehicle_acquisition_purchase_price'.tr(),
                v.purchasePrice == null
                    ? null
                    : '${VehicleDetailFormatters.formatNumber(v.purchasePrice!)} DA',
              ),
              _field('fournisseur'.tr(), v.supplier),
              _field('vehicle_acquisition_warranty_end'.tr(), _date(v.warrantyEndDate)),
              _field('vehicle_acquisition_fleet_number'.tr(), v.fleetNumber),
            ]),
            _group('vehicle_record_metadata_group'.tr(), [
              _field('vehicle_record_created_at'.tr(), _date(v.createdAt)),
              _field('vehicle_record_updated_at'.tr(), _date(v.updatedAt)),
            ]),
          ],
        );
      default:
        return const SizedBox.shrink();
    }
  }

  String _parkingDateTime(DateTime value) {
    final date = value.toLocal();
    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');
    final hour = date.hour.toString().padLeft(2, '0');
    final minute = date.minute.toString().padLeft(2, '0');
    return '$day/$month/${date.year} à $hour:$minute';
  }

  String _parkingDuration(DateTime startAt) {
    final elapsed = DateTime.now().difference(startAt.toLocal());
    if (elapsed.isNegative) return 'Démarrage à venir';
    if (elapsed.inDays > 0) {
      final remainingHours = elapsed.inHours.remainder(24);
      return '${elapsed.inDays} j $remainingHours h';
    }
    if (elapsed.inHours > 0) {
      return '${elapsed.inHours} h ${elapsed.inMinutes.remainder(60)} min';
    }
    return '${elapsed.inMinutes} min';
  }

  String _parkingSourceLabel(ParkingAssignmentSource source) {
    switch (source) {
      case ParkingAssignmentSource.manual:
        return 'Saisie manuelle';
      case ParkingAssignmentSource.connectScan:
        return 'Parcoto Connect';
      case ParkingAssignmentSource.import:
        return 'Import';
      case ParkingAssignmentSource.system:
        return 'Système';
    }
  }

  Widget _parkingAssignmentPanel(Color accent) {
    return _panel(
      'Stationnement actuel',
      FluentIcons.car,
      accent,
      [
        FutureBuilder<_VehicleParkingSnapshot>(
          future: _parkingFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(child: ProgressRing()),
              );
            }
            if (snapshot.hasError) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Impossible de lire l’affectation de stationnement.',
                    style: const TextStyle(color: Color(0xFFE3A33D)),
                  ),
                  const SizedBox(height: 8),
                  Button(
                    onPressed: _refreshParkingSnapshot,
                    child: const Text('Réessayer'),
                  ),
                ],
              );
            }

            final data = snapshot.data;
            if (data == null || !data.moduleAvailable) {
              return Text(
                'Le contexte local du module Parking n’est pas disponible.',
                style: TextStyle(
                  color: Colors.grey[100],
                  fontSize: 11,
                  height: 1.4,
                ),
              );
            }

            final assignment = data.assignment;
            if (assignment == null) {
              final legacyLocation = v.emplacement?.trim();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _statusValue(
                    'Aucune affectation active',
                    'Ce véhicule n’occupe actuellement aucune place enregistrée.',
                    accent,
                  ),
                  if (legacyLocation != null && legacyLocation.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    _statusValue(
                      'Emplacement historique',
                      legacyLocation,
                      accent,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Cette valeur historique est conservée pour compatibilité ; '
                      'elle ne représente pas une affectation Parking active.',
                      style: TextStyle(
                        color: Colors.grey[100],
                        fontSize: 11,
                        height: 1.4,
                      ),
                    ),
                  ],
                ],
              );
            }

            final space = data.space;
            final zone = data.zone;
            final lot = data.lot;
            final site = data.site;
            if (space == null || zone == null || lot == null) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _statusValue(
                    'Affectation active',
                    'Référence de place ou de parking incomplète.',
                    accent,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Affectation : ${assignment.id}',
                    style: TextStyle(
                      color: Colors.grey[100],
                      fontSize: 11,
                    ),
                  ),
                ],
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _statusValue('Site', site?.name ?? 'Site non renseigné', accent),
                const SizedBox(height: 8),
                _statusValue('Parking', lot.name, accent),
                const SizedBox(height: 8),
                _statusValue('Zone', zone.name, accent),
                const SizedBox(height: 8),
                _statusValue('Place', space.code, accent),
                const SizedBox(height: 8),
                _statusValue(
                  'Depuis',
                  _parkingDateTime(assignment.startAt),
                  accent,
                ),
                const SizedBox(height: 8),
                _statusValue(
                  'Durée',
                  _parkingDuration(assignment.startAt),
                  accent,
                ),
                const SizedBox(height: 8),
                Text(
                  'Source : ${_parkingSourceLabel(assignment.source)}',
                  style: TextStyle(
                    color: Colors.grey[100],
                    fontSize: 11,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Button(
                      onPressed: _refreshParkingSnapshot,
                      child: const Text('Actualiser'),
                    ),
                    if (widget.onOpenParking != null)
                      FilledButton(
                        onPressed: () =>
                            widget.onOpenParking!(lot.id, space.id),
                        child: const Text('Voir sur le plan'),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _gpsParkingSection(Color accent) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _heading(
          'vehicle_location_parking_title'.tr(),
          'vehicle_location_parking_description'.tr(),
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final twoColumns = constraints.maxWidth >= ParcotoTokens.mobileBreakpoint;
            final cardWidth = twoColumns
                ? (constraints.maxWidth - 14) / 2
                : constraints.maxWidth;
            return Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                SizedBox(
                  width: cardWidth,
                  child: _panel(
                    'vehicle_gps_tracking_title'.tr(),
                    FluentIcons.car,
                    accent,
                    [
                      _statusValue(
                        'vehicle_gps_last_position_received'.tr(),
                        'vehicle_gps_no_data'.tr(),
                        accent,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'vehicle_gps_unconnected_source'.tr(),
                        style: TextStyle(
                          color: Colors.grey[100],
                          fontSize: 11,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: cardWidth,
                  child: _parkingAssignmentPanel(accent),
                ),
              ],
            );
          },
        ),
      ],
    );
  }


  Widget _overview(Color accent) {
    final documents = VehicleProvider.documentsVehicules.values
        .where(_matchesVehicleDocument)
        .toList()
      ..sort((a, b) {
        final aDate = a.dateExpiration;
        final bDate = b.dateExpiration;
        if (aDate == null && bDate == null) return a.nom.compareTo(b.nom);
        if (aDate == null) return 1;
        if (bDate == null) return -1;
        return aDate.compareTo(bDate);
      });
    // While the provider is still downloading, show documents as unverified.
    // Only display an empty-state after Appwrite confirms a successful empty result.
    final documentsUnavailable =
        _documentsLoadFailed || !VehicleProvider.downloadedDocuments;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final registeredDocuments = documents.map((document) {
      final expiration = document.dateExpiration;
      final expiryDay = expiration == null
          ? null
          : DateTime(expiration.year, expiration.month, expiration.day);
      final expired = expiryDay != null && expiryDay.isBefore(today);
      final daysRemaining = expiryDay?.difference(today).inDays;
      final warning = expiration == null ||
          expired ||
          (daysRemaining != null && daysRemaining <= 30);
      final statusLabel = expiration == null
          ? 'Échéance non renseignée'
          : expired
              ? 'Document expiré'
              : daysRemaining == 0
                  ? 'Expire aujourd’hui'
                  : daysRemaining != null && daysRemaining <= 30
                      ? 'Expire dans $daysRemaining jours'
                      : 'Valide';
      return (
        title: document.nom.trim().isEmpty
            ? 'Document sans nom'
            : document.nom.trim(),
        expiryLabel: expiration == null
            ? 'Date d’expiration inconnue'
            : 'Expiration : ${_date(expiration)}',
        statusLabel: statusLabel,
        warning: warning,
        expired: expired,
      );
    }).toList(growable: false);

    final documentsWithExpiry = documents
        .where((document) => document.dateExpiration != null)
        .toList()
      ..sort((a, b) => a.dateExpiration!.compareTo(b.dateExpiration!));
    String? nearestDocumentLabel;
    if (!documentsUnavailable && documentsWithExpiry.isNotEmpty) {
      final upcomingDocuments = documentsWithExpiry.where((document) {
        final date = document.dateExpiration!;
        return !DateTime(date.year, date.month, date.day).isBefore(today);
      }).toList(growable: false);
      final nextDocument = upcomingDocuments.isNotEmpty
          ? upcomingDocuments.first
          : documentsWithExpiry.first;
      final nextDate = nextDocument.dateExpiration!;
      final isPast = DateTime(nextDate.year, nextDate.month, nextDate.day)
          .isBefore(today);
      nearestDocumentLabel =
          '${nextDocument.nom.trim().isEmpty ? 'Document' : nextDocument.nom.trim()}'
          ' • ${_date(nextDate)}${isPast ? ' (échue)' : ''}';
    }

    final latestActivity =
        _vehicleStates.isEmpty ? null : _vehicleStates.first;
    final driversForVehicle = _driversMatchingVehicleRegistration();
    final assignedDriverName = driversForVehicle.length == 1
        ? driversForVehicle.single.getName().trim()
        : driversForVehicle.length > 1
            ? '${driversForVehicle.length} conducteurs associés'
            : null;
    final currentStatus = _vehicleOperationalLabel();

    return VehicleOverviewDashboard(
      showHero: false,
      vehicle: v,
      statusLabel: currentStatus,
      driverName: assignedDriverName,
      documentsCount: documentsUnavailable ? null : documents.length,
      registeredDocuments:
          documentsUnavailable ? const [] : registeredDocuments,
      nearestDocumentLabel:
          documentsUnavailable ? null : nearestDocumentLabel,
      latestActivityLabel: latestActivity == null
          ? null
          : VehiclesUtilities.getEtatName(latestActivity.type).tr(),
      latestActivityDate: latestActivity == null
          ? null
          : _date(latestActivity.date ??
              latestActivity.updatedAt ??
              latestActivity.createdAt),
      latestActivityNote: latestActivity?.remarque,
      recentActivities: _vehicleStates.take(3).map((state) => (
        title: VehiclesUtilities.getEtatName(state.type).tr(),
        date: _date(state.date ?? state.updatedAt ?? state.createdAt),
        note: state.remarque,
      )).toList(growable: false),
      loadingActivity: _loadingHistory && latestActivity == null,
      activityError: _historyLoadFailed,
      onRetryActivity: _loadHistory,
      onOpenIdentification: () => _selectSection(1),
      onOpenAssignment: () => _selectSection(3),
      onOpenLocation: () => _selectSection(4),
      onOpenDocuments: () => _selectSection(5),
      onOpenMaintenance: () => _selectSection(6),
      onOpenHistory: () => _selectSection(7),
      onOpenAcquisition: () => _selectSection(8),
    );
  }

  Widget _panel(
          String title, IconData icon, Color accent, List<Widget> children) =>
      Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(17),
        decoration: BoxDecoration(
          color: FluentTheme.of(context).micaBackgroundColor,
          border: Border.all(color: Colors.grey[30]),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(icon, color: accent, size: 16),
              const SizedBox(width: 9),
              Text(title,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w700)),
            ]),
            const SizedBox(height: 16),
            ...children,
          ],
        ),
      );

  Widget _statusValue(String label, String value, Color accent) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: TextStyle(color: Colors.grey[100], fontSize: 11)),
          const SizedBox(height: 5),
          Text(value,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style:
                  const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ],
      );

  Widget _historySection(Color accent) {
    if (_loadingHistory && _vehicleStates.isEmpty) {
      return const Center(child: Padding(
        padding: EdgeInsets.all(36), child: ProgressRing()));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _heading('vehicle_history_title'.tr(),
            'vehicle_history_description'.tr()),
        _panel('vehicle_history_events_group'.tr(), FluentIcons.document, accent, [
          if (_historyLoadFailed)
            _retryNotice(
              'vehicle_history_load_failed'.tr(),
              _loadHistory,
            ),
          if (_vehicleStates.isEmpty && !_historyLoadFailed)
            _emptyInline('vehicle_history_empty'.tr())
          else
            ..._vehicleStates.map((state) => Padding(
              padding: const EdgeInsets.only(bottom: 13),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(FluentIcons.chevron_right, color: accent, size: 16),
                  const SizedBox(width: 10),
                  Expanded(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        VehiclesUtilities.getEtatName(state.type).tr(),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${_date(state.date ?? state.updatedAt ?? state.createdAt)}'
                        '${state.ordreNum == null ? '' : ' • ${'vehicle_history_order_number'.tr()} #${state.ordreNum}'}',
                        style: TextStyle(color: Colors.grey[100], fontSize: 11)),
                      if (state.type == 2 &&
                          state.valeur != null &&
                          state.valeur! > 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            '${'vehicle_history_repair_amount'.tr()}: ${VehicleDetailFormatters.formatNumber(state.valeur!)} DA',
                            style: TextStyle(
                              color: Colors.grey[100],
                              fontSize: 11,
                            ),
                          ),
                        ),
                      if (state.remarque?.trim().isNotEmpty == true)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            state.remarque!,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                    ],
                  )),
                ],
              ),
            )),
        ]),
        if (_loadingHistory)
          const Padding(
            padding: EdgeInsets.all(8),
            child: Center(child: ProgressRing()),
          ),
      ],
    );
  }

  Widget _maintenanceSection(Color accent) {
    final repairs = RepairProvider.reparations.values.where((repair) =>
        VehicleDetailFormatters.sameRegistration(
          repair.vehiculemat,
          v.matricule,
        ) ||
        repair.vehicule == v.id).toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    final sheets = _receptionSheets;
    final recordedCosts = sheets
        .where((sheet) => sheet.reparationCost != null)
        .map((sheet) => sheet.reparationCost!)
        .toList(growable: false);
    final totalCost = recordedCosts.fold<double>(0, (sum, value) => sum + value);
    final costLabel = recordedCosts.isEmpty
        ? 'vehicle_not_provided'.tr()
        : '${VehicleDetailFormatters.formatNumber(totalCost)} DA';

    if (_loadingMaintenance && repairs.isEmpty && sheets.isEmpty) {
      return const Center(child: Padding(
        padding: EdgeInsets.all(36), child: ProgressRing()));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _heading('vehicle_maintenance_title'.tr(),
            'vehicle_maintenance_description'.tr()),
        LayoutBuilder(builder: (context, constraints) {
          final columns = constraints.maxWidth >= ParcotoTokens.tabletBreakpoint
              ? 3
              : constraints.maxWidth >= ParcotoTokens.mobileBreakpoint
                  ? 2
                  : 1;
          final width =
              (constraints.maxWidth - (columns - 1) * 12) / columns;
          return Wrap(spacing: 12, runSpacing: 12, children: [
            _metric(width, FluentIcons.repair, 'orderreparations'.tr(),
                repairs.length.toString(), accent),
            _metric(width, FluentIcons.document, 'fichesreception'.tr(),
                sheets.length.toString(), accent),
            _metric(width, FluentIcons.money, 'vehicle_maintenance_recorded_cost'.tr(),
                costLabel, accent),
          ]);
        }),
        const SizedBox(height: 20),
        if (_maintenanceLoadFailed)
          _retryNotice(
            'vehicle_maintenance_load_failed'.tr(),
            _loadMaintenance,
          ),
        _panel('orderreparations'.tr(), FluentIcons.repair, accent, [
          if (repairs.isEmpty && !_maintenanceLoadFailed)
            _emptyInline('vehicle_maintenance_no_repair_orders'.tr())
          else if (repairs.isNotEmpty)
            ...repairs.map((repair) => _repairRow(repair, accent)),
        ]),
        _panel('fichesreception'.tr(), FluentIcons.document, accent, [
          if (sheets.isEmpty && !_maintenanceLoadFailed)
            _emptyInline('vehicle_maintenance_no_reception_sheets'.tr())
          else if (sheets.isNotEmpty)
            ...sheets.map((sheet) => _receptionRow(sheet, accent)),
        ]),
        if (_loadingMaintenance)
          const Padding(
            padding: EdgeInsets.all(8),
            child: Center(child: ProgressRing()),
          ),
      ],
    );
  }

  Widget _repairRow(Reparation repair, Color accent) => LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 460;
          final details = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${'vehicle_maintenance_repair_order_label'.tr()} #${repair.numero}',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                '${_date(repair.date)} • ${repair.prestatairenom ?? 'vehicle_maintenance_provider_missing'.tr()}',
                style: TextStyle(color: Colors.grey[100], fontSize: 11),
              ),
              if (repair.remarque?.trim().isNotEmpty == true)
                Text(
                  repair.remarque!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.grey[100], fontSize: 11),
                ),
            ],
          );
          final statusColor = repair.etat == 2
              ? Colors.green
              : repair.etat == 1
                  ? accent
                  : repair.etat == null || repair.etat == 0
                      ? Colors.orange
                      : Colors.grey[100];
          final status = _chip(
            VehicleDetailFormatters.repairStatusKey(repair.etat).tr(),
            statusColor,
          );

          return Padding(
            padding: const EdgeInsets.only(bottom: 13),
            child: compact
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(FluentIcons.repair, color: accent, size: 17),
                          const SizedBox(width: 10),
                          Expanded(child: details),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: status,
                      ),
                    ],
                  )
                : Row(
                    children: [
                      Icon(FluentIcons.repair, color: accent, size: 17),
                      const SizedBox(width: 10),
                      Expanded(child: details),
                      const SizedBox(width: 10),
                      status,
                    ],
                  ),
          );
        },
      );

  Widget _receptionRow(FicheReception sheet, Color accent) =>
      LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 460;
          final details = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${'vehicle_maintenance_reception_sheet_label'.tr()} #${sheet.numero}',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                '${'vehicle_maintenance_entry_date'.tr()}: ${_date(sheet.dateEntre)}'
                '${sheet.dateSortie == null ? ' • ${'vehicle_maintenance_still_open'.tr()}' : ' • ${'vehicle_maintenance_exit_date'.tr()}: ${_date(sheet.dateSortie)}'}',
                style: TextStyle(color: Colors.grey[100], fontSize: 11),
              ),
              if (sheet.kilometrage != null)
                Text(
                  '${'kilometrage'.tr()}: ${sheet.kilometrage} km',
                  style: TextStyle(color: Colors.grey[100], fontSize: 11),
                ),
              if (sheet.remarque?.trim().isNotEmpty == true)
                Text(
                  sheet.remarque!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.grey[100], fontSize: 11),
                ),
            ],
          );
          final cost = sheet.reparationCost == null
              ? null
              : Text(
                  '${VehicleDetailFormatters.formatNumber(sheet.reparationCost!)} DA',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                );

          return Padding(
            padding: const EdgeInsets.only(bottom: 13),
            child: compact
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(FluentIcons.document, color: accent, size: 17),
                          const SizedBox(width: 10),
                          Expanded(child: details),
                        ],
                      ),
                      if (cost != null) ...[
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerRight,
                          child: cost,
                        ),
                      ],
                    ],
                  )
                : Row(
                    children: [
                      Icon(FluentIcons.document, color: accent, size: 17),
                      const SizedBox(width: 10),
                      Expanded(child: details),
                      if (cost != null) ...[
                        const SizedBox(width: 10),
                        cost,
                      ],
                    ],
                  ),
          );
        },
      );

  Widget _emptyInline(String message) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Text(message,
        style: TextStyle(color: Colors.grey[100], fontSize: 12)),
  );

  Widget _retryNotice(String message, VoidCallback onRetry) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Colors.orange.withValues(alpha: .08),
      border: Border.all(color: Colors.orange.withValues(alpha: .28)),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 8,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: Text(
            message,
            style: TextStyle(color: Colors.grey[100], fontSize: 12),
          ),
        ),
        Button(
          onPressed: onRetry,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(FluentIcons.refresh, size: 12),
              SizedBox(width: 6),
              Text('retry'.tr()),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _documentsSection(Color accent) {
    context.watch<VehicleProvider>();
    final documents = VehicleProvider.documentsVehicules.values
        .where(_matchesVehicleDocument)
        .toList()
      ..sort((a, b) {
        final aDate = a.dateExpiration;
        final bDate = b.dateExpiration;
        if (aDate == null && bDate == null) return a.nom.compareTo(b.nom);
        if (aDate == null) return 1;
        if (bDate == null) return -1;
        return aDate.compareTo(bDate);
      });

    if (VehicleProvider.downloadingDocuments && documents.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(40),
          child: ProgressRing(),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _heading(
          'vehicle_documents_title'.tr(),
          'vehicle_documents_description'.tr(),
        ),
        if (_documentsLoadFailed)
          _retryNotice(
            'vehicle_documents_load_failed'.tr(),
            () => _loadDocuments(force: true),
          ),
        LayoutBuilder(
          builder: (context, constraints) {
            final twoColumns = constraints.maxWidth >= 440;
            final cardWidth = twoColumns
                ? (constraints.maxWidth - 12) / 2
                : constraints.maxWidth;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                SizedBox(
                  width: cardWidth,
                  child: _documentSummary(
                    'vehicle_details_registered_documents'.tr(),
                    documents.length.toString(),
                    FluentIcons.document,
                    accent,
                  ),
                ),
                SizedBox(
                  width: cardWidth,
                  child: _documentSummary(
                    'vehicle_details_with_deadline'.tr(),
                    documents.where((d) => d.dateExpiration != null).length.toString(),
                    FluentIcons.calendar,
                    accent,
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        if (documents.isEmpty && !_documentsLoadFailed)
          _empty(
            FluentIcons.document,
            'vehicle_documents_empty_title'.tr(),
            'vehicle_documents_empty_description'.tr(),
            'vehicle_documents_empty_badge'.tr(),
          )
        else if (documents.isNotEmpty)
          ...documents.map((document) => _documentTile(document, accent)),
        Align(
          alignment: Alignment.centerRight,
          child: Button(
            onPressed: VehicleProvider.downloadingDocuments
                ? null
                : () => _loadDocuments(force: true),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(FluentIcons.refresh, size: 13),
                const SizedBox(width: 7),
                Text(VehicleProvider.downloadingDocuments
                    ? 'vehicle_documents_refreshing'.tr()
                    : 'actu'.tr()),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'vehicle_documents_attachment_note'.tr(),
          style: TextStyle(color: Colors.grey[100], fontSize: 11),
        ),
      ],
    );
  }

  Widget _documentSummary(
    String label,
    String value,
    IconData icon,
    Color accent,
  ) =>
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          border: Border.all(color: Colors.grey[30]),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Row(
          children: [
            Icon(icon, color: accent, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style: TextStyle(color: Colors.grey[100], fontSize: 11)),
                  const SizedBox(height: 4),
                  Text(value,
                      style: const TextStyle(
                          fontSize: 17, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ],
        ),
      );

  Future<void> _downloadDocumentAttachment(
    DocumentVehicle document,
  ) async {
    final fileId = document.fileId?.trim() ?? '';
    final client = DatabaseGetter.client;
    if (fileId.isEmpty || client == null) return;

    try {
      final bytes = await Storage(client).getFileDownload(
        bucketId: 'images',
        fileId: fileId,
      );
      await FilePicker.saveFile(
        dialogTitle: 'vehicle_doc_download_title'.tr(),
        fileName: document.fileName?.trim().isNotEmpty == true
            ? document.fileName!.trim()
            : 'document-$fileId',
        bytes: bytes,
        mimeType: document.mimeType ?? 'application/octet-stream',
      );
    } catch (error) {
      if (!mounted) return;
      displayInfoBar(
        context,
        builder: (context, close) => InfoBar(
          title: Text('vehicle_doc_download_failed'.tr()),
          content: Text(error.toString()),
          severity: InfoBarSeverity.error,
        ),
        duration: snackbarShortDuration,
      );
    }
  }

  Widget _documentTile(DocumentVehicle document, Color accent) {
    final expiration = document.dateExpiration;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final expiryDay = expiration == null
        ? null
        : DateTime(expiration.year, expiration.month, expiration.day);
    final expired = expiryDay != null && expiryDay.isBefore(today);
    final daysRemaining = expiryDay?.difference(today).inDays;
    final status = expiration == null
        ? 'vehicle_document_expiry_unknown'.tr()
        : expired
            ? 'vehicle_document_expired'.tr()
            : daysRemaining == 0
                ? 'vehicle_document_expires_today'.tr()
                : daysRemaining != null && daysRemaining <= 30
                    ? 'vehicle_document_expires_soon'.tr()
                    : 'vehicle_document_valid'.tr();
    final statusColor = expiration == null
        ? Colors.grey[100]
        : expired
            ? Colors.red
            : daysRemaining != null && daysRemaining <= 30
                ? Colors.orange
                : accent;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: FluentTheme.of(context).micaBackgroundColor,
        border: Border.all(color: Colors.grey[30]),
        borderRadius: BorderRadius.circular(11),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 420;
          final leading = Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(FluentIcons.document, color: accent, size: 19),
          );
          final details = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                document.nom.trim().isEmpty
                    ? 'vehicle_document_unnamed'.tr()
                    : document.nom,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                expiration == null
                    ? 'vehicle_document_expiry_missing'.tr()
                    : '${'vehicle_document_expiry_prefix'.tr()}: ${_date(expiration)}',
                style: TextStyle(color: Colors.grey[100], fontSize: 11),
              ),
              if (document.documentType?.trim().isNotEmpty == true)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    ('vehicle_doc_type_${document.documentType!}').tr(),
                    style: TextStyle(color: accent, fontSize: 11),
                  ),
                ),
              if (document.issueDate != null)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(
                    '${'vehicle_doc_issue_date_prefix'.tr()}: ${_date(document.issueDate)}',
                    style: TextStyle(color: Colors.grey[100], fontSize: 10),
                  ),
                ),
              if (document.fileId?.isNotEmpty == true)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(
                    document.fileName?.trim().isNotEmpty == true
                        ? document.fileName!.trim()
                        : 'vehicle_doc_attachment_available'.tr(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Colors.grey[100], fontSize: 10),
                  ),
                ),
            ],
          );
          final statusBadge = _chip(status, statusColor);

          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    leading,
                    const SizedBox(width: 12),
                    Expanded(child: details),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    statusBadge,
                    if (document.fileId?.isNotEmpty == true) ...[
                      const SizedBox(width: 8),
                      IconButton(
                        icon: const Icon(FluentIcons.download, size: 15),
                        onPressed: () => _downloadDocumentAttachment(document),
                      ),
                    ],
                  ],
                ),
              ],
            );
          }

          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              leading,
              const SizedBox(width: 12),
              Expanded(child: details),
              const SizedBox(width: 10),
              statusBadge,
              if (document.fileId?.isNotEmpty == true) ...[
                const SizedBox(width: 8),
                IconButton(
                  icon: const Icon(FluentIcons.download, size: 15),
                  onPressed: () => _downloadDocumentAttachment(document),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _section(String title, String desc, List<Widget> groups) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [_heading(title, desc), ...groups],
      );

  Widget _heading(String title, String desc) => Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(desc,
                style: TextStyle(color: Colors.grey[100], fontSize: 12)),
          ],
        ),
      );

  Widget _group(String title, List<_VehicleField> fields) {
    final visible = fields.where((f) => f.hasValue).toList();
    if (visible.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(17),
      decoration: BoxDecoration(
        color: FluentTheme.of(context).micaBackgroundColor,
        border: Border.all(color: Colors.grey[30]),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style:
                  const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
          const SizedBox(height: 14),
          LayoutBuilder(builder: (context, c) {
            final cols = c.maxWidth >= ParcotoTokens.tabletBreakpoint
                ? 3
                : c.maxWidth >= ParcotoTokens.mobileBreakpoint
                    ? 2
                    : 1;
            final w = (c.maxWidth - (cols - 1) * 18) / cols;
            return Wrap(
              spacing: 18,
              runSpacing: 16,
              children: visible.map((f) => SizedBox(width: w, child: f)).toList(),
            );
          }),
        ],
      ),
    );
  }

  _VehicleField _field(String label, String? raw) =>
      _VehicleField(label, val(raw));
  
  Widget _metric(double width, IconData icon, String label, String data, Color accent) =>
      Container(
        width: width,
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(
          color: FluentTheme.of(context).micaBackgroundColor,
          border: Border.all(color: Colors.grey[30]),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(children: [
          Icon(icon, color: accent, size: 20),
          const SizedBox(width: 12),
          Expanded(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(color: Colors.grey[100], fontSize: 11)),
              const SizedBox(height: 5),
              Text(data, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            ],
          )),
        ]),
      );

  Widget _empty(IconData icon, String title, String desc, String status) =>
      Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 560),
          padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
          child: Column(
            children: [
              Icon(icon, size: 38, color: Colors.grey[100]),
              const SizedBox(height: 18),
              Text(title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text(desc,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey[100], height: 1.5)),
              const SizedBox(height: 18),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                    color: Colors.grey[20],
                    borderRadius: BorderRadius.circular(20)),
                child: Text(status,
                    style: const TextStyle(
                        fontSize: 11, fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ),
      );
  @override
  void dispose() {
    ParkingServices.active.removeListener(_onParkingServicesChanged);
    _contentScrollController.dispose();
    super.dispose();
  }
}

class _VehicleSectionNavigationDelegate
    extends SliverPersistentHeaderDelegate {
  final double height;
  final Widget child;

  const _VehicleSectionNavigationDelegate({
    required this.height,
    required this.child,
  });

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return SizedBox.expand(child: child);
  }

  @override
  bool shouldRebuild(
    covariant _VehicleSectionNavigationDelegate oldDelegate,
  ) =>
      oldDelegate.height != height || oldDelegate.child != child;
}

class _VehicleField extends StatelessWidget {
  final String label;
  final String value;
  const _VehicleField(this.label, this.value);
  bool get hasValue => value != 'vehicle_not_provided'.tr();
  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: Colors.grey[100],
              fontSize: 11,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 5),
          SelectableText(
            value,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              height: 1.4,
            ),
          ),
        ],
      );
}
