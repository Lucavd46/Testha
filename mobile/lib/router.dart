import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'core/api/field_reports.dart';
import 'core/api/outing_check.dart';
import 'core/api/repository.dart';
import 'core/auth/auth_controller.dart';
import 'features/admin/admin_screens.dart';
import 'features/admin/deposit_screens.dart';
import 'features/admin/piece_screens.dart';
import 'features/assistant/assistant_screen.dart';
import 'features/assistant/copilot3_screens.dart';
import 'features/auth/auth_screens.dart';
import 'features/auth/password_screens.dart';
import 'features/auth/welcome_screen.dart';
import 'features/auth/your_data_screen.dart';
import 'features/autonomy/autonomy.dart';
import 'features/beta/feedback_screen.dart';
import 'features/beta/inbox_screen.dart';
import 'features/explore/explore_screen.dart';
import 'features/explore/place_detail_screen.dart';
import 'features/home/home_screen.dart';
import 'features/help/help_form.dart';
import 'features/help/help_need_screen.dart';
import 'features/help/help_screen.dart';
import 'features/help/received_help_screen.dart';
import 'features/life/helpers_screen.dart';
import 'features/life/life_screen.dart';
import 'features/life/widget_screen.dart';
import 'features/life/life_settings_screen.dart';
import 'features/life/routines_screen.dart';
import 'features/life/share_schedule_screen.dart';
import 'features/pass/pass_screens.dart';
import 'features/together/together_screens.dart';
import 'features/together/thread_screen.dart';
import 'features/together/group_chat_screen.dart';
import 'features/together/group_screens.dart';
import 'features/together/ideas_screen.dart';
import 'features/together/invitations_screen.dart';
import 'features/together/links_screens.dart';
import 'features/together/consult_screens.dart';
import 'features/together/free_ranges_screen.dart';
import 'features/together/meet_form.dart';
import 'features/together/meet_screen.dart';
import 'features/together/my_reports_screen.dart';
import 'features/together/notifications_screen.dart';
import 'features/together/outing_detail.dart';
import 'features/together/outing_form.dart';
import 'features/together/poll_screens.dart';
import 'features/together/safety_screens.dart';
import 'features/together/sharing_screen.dart';
import 'features/together/summary_screen.dart';
import 'features/together/visibility_screen.dart';
import 'features/moderation/history_screen.dart';
import 'features/moderation/moderation_screen.dart';
import 'features/moderation/queue_screen.dart';
import 'features/moderation/report_screen.dart';
import 'features/night/night_screens.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'features/planner/fallback_screen.dart';
import 'features/outing/outing_problem_screen.dart';
import 'features/outing/outing_screen.dart';
import 'features/outing/reuse_screens.dart';
import 'features/outing/review_screen.dart';
import 'features/explore/report_screen.dart';
import 'features/planner/idea_forms.dart';
import 'features/planner/ideas_screen.dart';
import 'features/planner/spontaneous_screen.dart';
import 'features/accesses/access_screen.dart';
import 'features/accesses/door_screens.dart';
import 'features/equipment/breakdown_screen.dart';
import 'features/equipment/equipment_screens.dart';
import 'features/equipment/outing_prep_screen.dart';
import 'features/say/reach_screen.dart';
import 'features/say/say_screens.dart';
import 'features/requests/reply_screen.dart';
import 'features/requests/request_screens.dart';
import 'features/costs/cost_form.dart';
import 'features/costs/costs_screens.dart';
import 'features/homes/home_forms.dart';
import 'features/homes/home_screens.dart';
import 'features/homes/home_visit_screen.dart';
import 'features/rooms/lodging_screens.dart';
import 'features/trips/trip_dossier_screen.dart';
import 'features/trips/trip_item_screen.dart';
import 'features/trips/trip_screen.dart';
import 'features/trips/trips_screen.dart';
import 'features/planner/outing_check_screen.dart';
import 'features/planner/venue_questions_screen.dart';
import 'features/planner/plan_edit_screen.dart';
import 'features/planner/plan_screens.dart';
import 'features/planner/prepare_screen.dart';
import 'features/planner/share_outing_screen.dart';
import 'features/profile/account_screens.dart';
import 'features/profile/legal_screen.dart';
import 'features/profile/profile_screens.dart';
import 'design/widgets/common.dart';
import 'shell.dart';
import 'seuil.dart';

/// Écrans d'avant connexion : fermés une fois connecté. « Vos données » se lit dans les deux cas.
const _signedOutOnly = {'/login', '/register', '/welcome', '/forgot-password'};

final routerProvider = Provider<GoRouter>((ref) {
  final beta = ref.watch(seuilProvider);
  final refresh = ValueNotifier(0);
  ref.listen(authProvider, (_, _) => refresh.value++);
  ref.onDispose(refresh.dispose);
  return GoRouter(
    initialLocation: '/home',
    refreshListenable: refresh,
    errorBuilder: (context, _) => const _UnknownPage(),
    redirect: (context, state) {
      final auth = ref.read(authProvider);
      final status = auth.status;
      final loc = state.matchedLocation;
      final inAuth = _signedOutOnly.contains(loc) || loc == '/splash';
      if (status == AuthStatus.unknown) return loc == '/splash' ? null : '/splash';
      if (status == AuthStatus.signedOut) return _signedOutOnly.contains(loc) || loc == '/your-data' ? null : '/login';
      if (beta && frozenPath(state.uri.toString())) return '/home';
      if (inAuth) return auth.needsOnboarding ? '/onboarding' : '/home';
      return null;
    },
    routes: [
      GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(path: '/register', builder: (_, _) => const RegisterScreen()),
      GoRoute(path: '/welcome', builder: (_, _) => const WelcomeScreen()),
      GoRoute(path: '/forgot-password', builder: (_, _) => const ForgotPasswordScreen()),
      GoRoute(path: '/your-data', builder: (_, _) => const YourDataScreen()),
      GoRoute(path: '/onboarding', builder: (_, _) => const OnboardingScreen()),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => AppShell(shell: shell),
        branches: [
          StatefulShellBranch(routes: [GoRoute(path: '/home', builder: (_, _) => const HomeScreen())]),
          if (beta)
            StatefulShellBranch(routes: [GoRoute(path: '/sorties', builder: (_, _) => const HomeScreen(outings: true))])
          else ...[
          StatefulShellBranch(routes: [GoRoute(path: '/explore', builder: (_, _) => const ExploreScreen())]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/assistant', builder: (_, s) => AssistantScreen(initialMessage: s.uri.queryParameters['q'], planId: s.uri.queryParameters['planId'])),
          ]),
          StatefulShellBranch(routes: [GoRoute(path: '/calendar', builder: (_, _) => const LifeScreen())]),
          ],
          StatefulShellBranch(routes: [GoRoute(path: '/profile', builder: (_, _) => const ProfileScreen())]),
        ],
      ),
      if (beta) ...[
        GoRoute(path: '/calendar', redirect: (_, _) => '/home'),
        GoRoute(path: '/explore', builder: (_, _) => const ExploreScreen()),
        GoRoute(path: '/assistant', builder: (_, s) => AssistantScreen(initialMessage: s.uri.queryParameters['q'], planId: s.uri.queryParameters['planId'])),
      ],
      GoRoute(path: '/places/:id', builder: (_, s) => PlaceDetailScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/planner', builder: (_, s) => beta ? PrepareScreen(initial: s.uri.queryParameters['q']) : PlannerScreen(initialIntent: s.uri.queryParameters['q'], placeId: s.uri.queryParameters['placeId'])),
      GoRoute(path: '/plans/:id', builder: (_, s) => PlanDetailScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/plans/:id/partager', builder: (_, s) => ShareOutingScreen(planId: s.pathParameters['id']!)),
      GoRoute(path: '/plans/:id/edit', builder: (_, s) => PlanEditScreen(planId: s.pathParameters['id']!, departAt: s.uri.queryParameters['depart'])),
      GoRoute(path: '/plans/:id/questions', builder: (_, s) => VenueQuestionsScreen(planId: s.pathParameters['id']!)),
      GoRoute(path: '/outing', builder: (_, _) => const OutingScreen()),
      GoRoute(path: '/outing/problem', builder: (_, s) => OutingProblemScreen(goHome: s.uri.queryParameters['now'] == '1')),
      GoRoute(path: '/outing-check', builder: (_, s) => OutingCheckScreen(key: ValueKey(s.uri.toString()), subject: OutingSubject.fromQuery(s.uri.queryParameters), from: s.extra is OutingTemplate ? s.extra! as OutingTemplate : null, start: s.extra is OutingStart ? s.extra! as OutingStart : null)),
      GoRoute(path: '/bilans', builder: (_, _) => const MyReviewsScreen()),
      GoRoute(path: '/modeles', builder: (_, _) => const TemplatesScreen()),
      GoRoute(path: '/plans/:id/bilan', builder: (_, s) => OutingReviewScreen(planId: s.pathParameters['id']!)),
      GoRoute(path: '/plans/:id/refaire', builder: (_, s) => ReuseScreen(planId: s.pathParameters['id']!)),
      GoRoute(path: '/places/:id/signaler', builder: (_, s) => ReportInfoScreen(placeId: s.pathParameters['id']!, name: s.uri.queryParameters['nom'] ?? 'Ce lieu', day: s.uri.queryParameters['jour'])),
      GoRoute(path: '/ideas', builder: (_, s) => IdeasScreen(window: s.uri.queryParameters['window'] ?? 'now')),
      GoRoute(path: '/accesses/:id', builder: (_, s) => AccessScreen(placeId: s.pathParameters['id']!, planId: s.uri.queryParameters['planId'])),
      GoRoute(path: '/accesses/:id/door', builder: (_, s) => DoorScreen(placeId: s.pathParameters['id']!, doorId: s.uri.queryParameters['id'])),
      GoRoute(path: '/accesses/:id/path', builder: (_, s) => PathScreen(placeId: s.pathParameters['id']!, doorId: s.uri.queryParameters['door'] ?? '', end: s.uri.queryParameters['end'] ?? 'inside', way: s.uri.queryParameters['way'] ?? 'both')),
      GoRoute(path: '/say', builder: (_, _) => const SayScreen()),
      GoRoute(path: '/say/show', builder: (_, s) => ShowPhraseScreen(id: s.uri.queryParameters['id'], text: s.extra as String?)),
      GoRoute(path: '/say/manage', builder: (_, _) => const ManagePhrasesScreen()),
      GoRoute(path: '/say/reach', builder: (_, _) => const ReachScreen()),
      GoRoute(path: '/equipment', builder: (_, _) => const EquipmentScreen()),
      GoRoute(path: '/equipment/item', builder: (_, s) => EquipmentItemScreen(id: s.uri.queryParameters['id'])),
      GoRoute(path: '/equipment/use', builder: (_, s) => EquipmentUseScreen(id: s.uri.queryParameters['id'] ?? '')),
      GoRoute(path: '/equipment/kit', builder: (_, s) => KitScreen(type: s.uri.queryParameters['type'] ?? 'short')),
      GoRoute(path: '/equipment/outings/:id', builder: (_, s) => OutingPrepScreen(planId: s.pathParameters['id']!)),
      GoRoute(path: '/equipment/breakdown', builder: (_, s) => BreakdownScreen(planId: s.uri.queryParameters['planId'])),
      GoRoute(path: '/requests', builder: (_, s) => RequestsScreen(from: s.uri.queryParameters)),
      GoRoute(path: '/requests/new', builder: (_, s) => NewRequestScreen(from: s.uri.queryParameters)),
      GoRoute(path: '/requests/:id', builder: (_, s) => RequestScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/requests/:id/reply', builder: (_, s) => ReplyScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/homes', builder: (_, _) => const HomesScreen()),
      GoRoute(path: '/homes/new', builder: (_, _) => const HomeFormScreen()),
      GoRoute(path: '/homes/search', builder: (_, _) => const HomeSearchScreen()),
      GoRoute(path: '/homes/:id', builder: (_, s) => HomeDetailScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/homes/:id/edit', builder: (_, s) => HomeFormScreen(id: s.pathParameters['id'])),
      GoRoute(path: '/homes/:id/visit', builder: (_, s) => HomeVisitScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/rooms', builder: (_, s) => LodgingsScreen(placeId: s.uri.queryParameters['placeId'], name: s.uri.queryParameters['name'], tripId: s.uri.queryParameters['tripId'], itemId: s.uri.queryParameters['itemId'])),
      GoRoute(path: '/rooms/:id', builder: (_, s) => LodgingScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/trips', builder: (_, _) => const TripsScreen()),
      GoRoute(path: '/trips/new', builder: (_, s) => NewTripScreen(planId: s.uri.queryParameters['planId'], title: s.uri.queryParameters['title'], startsOn: s.uri.queryParameters['from'], endsOn: s.uri.queryParameters['to'])),
      GoRoute(path: '/trips/:id', builder: (_, s) => TripScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/trips/:id/settings', builder: (_, s) => TripSettingsScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/trips/:id/item', builder: (_, s) => TripItemScreen(tripId: s.pathParameters['id']!, itemId: s.uri.queryParameters['item'], kind: s.uri.queryParameters['kind'], date: s.uri.queryParameters['date'], direction: s.uri.queryParameters['direction'])),
      GoRoute(path: '/trips/:id/dossier', builder: (_, s) => TripDossierScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/trips/:id/share', builder: (_, s) => TripShareScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/trips/:id/late/:itemId', builder: (_, s) => LateArrivalScreen(tripId: s.pathParameters['id']!, itemId: s.pathParameters['itemId']!)),
      GoRoute(path: '/ideas/time', builder: (_, s) => SpontaneousScreen(minutes: int.tryParse(s.uri.queryParameters['minutes'] ?? ''))),
      GoRoute(path: '/ideas/settings', builder: (_, _) => const IdeaSettingsScreen()),
      GoRoute(path: '/ideas/dismissed', builder: (_, _) => const DismissedIdeasScreen()),
      GoRoute(path: '/plans/:id/imprevu', builder: (_, s) => FallbackScreen(planId: s.pathParameters['id']!)),
      GoRoute(path: '/favorites', builder: (_, _) => const FavoritesScreen()),
      GoRoute(path: '/profile/needs', builder: (_, _) => const NeedsEditorScreen()),
      GoRoute(path: '/profile/display', builder: (_, _) => const DisplaySettingsScreen()),
      GoRoute(path: '/profile/widget', builder: (_, _) => const WidgetScreen()),
      GoRoute(path: '/profile/autonomy', builder: (_, _) => const AutonomySettingsScreen()),
      GoRoute(path: '/profile/privacy', builder: (_, _) => const PrivacyScreen()),
      GoRoute(path: '/profile/mobility', builder: (_, _) => const MobilityScreen()),
      GoRoute(path: '/profile/sessions', builder: (_, _) => const SessionsScreen()),
      GoRoute(path: '/profile/consents', builder: (_, _) => const ConsentsScreen()),
      GoRoute(path: '/profile/region', builder: (_, _) => const RegionScreen()),
      // Vague 8 : compte et bêta privée.
      GoRoute(path: '/profile/password', builder: (_, _) => const ChangePasswordScreen()),
      GoRoute(path: '/profile/legal', builder: (_, _) => const LegalScreen()),
      GoRoute(path: '/beta/feedback', builder: (_, _) => const FeedbackScreen()),
      GoRoute(path: '/beta/inbox', builder: (_, _) => const BetaInboxScreen()),
      GoRoute(path: '/moderation', builder: (_, _) => const ModerationScreen()),
      GoRoute(path: '/moderation/history', builder: (_, s) => ModerationHistoryScreen(key: ValueKey(s.uri.toString()), filter: s.uri.queryParameters['filter'] ?? 'all')),
      GoRoute(path: '/moderation/together/:id', builder: (_, s) => ModerationReportScreen(key: ValueKey(s.uri.path), id: s.pathParameters['id']!)),
      GoRoute(path: '/moderation/:kind', builder: (_, s) => ModerationQueueScreen(key: ValueKey(s.uri.path), kind: s.pathParameters['kind']!)),
      GoRoute(path: '/events', builder: (_, _) => Scaffold(appBar: AppBar(title: const Text('Concerts et sorties')), body: const EventsBrowser())),
      GoRoute(path: '/events/:id', builder: (_, s) => EventDetailScreen(id: s.pathParameters['id']!)),
      // Phase 3 : Freedom Life (fonctions secondaires du Planning) et Freedom Pass.
      GoRoute(path: '/life/routines', builder: (_, _) => const RoutinesScreen()),
      GoRoute(path: '/life/helpers', builder: (_, _) => const HelpersScreen()),
      GoRoute(path: '/life/help', builder: (_, _) => const HelpScreen()),
      GoRoute(path: '/life/help/new', builder: (_, s) => HelpFormScreen(draft: s.extra is HelpDraft ? s.extra! as HelpDraft : const HelpDraft())),
      GoRoute(path: '/life/help/:id', builder: (_, s) => HelpNeedScreen(key: ValueKey(s.uri.path), id: s.pathParameters['id']!)),
      // Sans le besoin déjà chargé (lien direct), sa fiche s'ouvre : elle mène à « Modifier ».
      GoRoute(path: '/life/help/:id/edit', builder: (_, s) => s.extra is HelpNeed ? HelpFormScreen(existing: s.extra! as HelpNeed) : HelpNeedScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/help/:id', builder: (_, s) => ReceivedHelpScreen(key: ValueKey(s.uri.path), id: s.pathParameters['id']!)),
      GoRoute(path: '/life/settings', builder: (_, _) => const LifeSettingsScreen()),
      GoRoute(path: '/life/share', builder: (_, _) => const ShareScheduleScreen()),
      GoRoute(path: '/together', builder: (_, _) => const TogetherScreen()),
      GoRoute(path: '/together/edit', builder: (_, _) => const TogetherEditorScreen()),
      GoRoute(path: '/together/discover', builder: (_, _) => const TogetherDiscoverScreen()),
      GoRoute(path: '/together/rules', builder: (_, _) => const CommunityRulesScreen()),
      GoRoute(path: '/together/sanctions', builder: (_, _) => const TogetherSanctionsScreen()),
      GoRoute(path: '/together/sanctions/:id/appeal', builder: (_, s) => TogetherAppealScreen(sanctionId: s.pathParameters['id']!)),
      GoRoute(path: '/together/groups', builder: (_, _) => const TogetherGroupsScreen()),
      GoRoute(path: '/together/groups/new', builder: (_, _) => const TogetherGroupFormScreen()),
      GoRoute(path: '/together/groups/:id', builder: (_, s) => TogetherGroupScreen(id: s.pathParameters['id']!, section: s.uri.queryParameters['section'] ?? 'outings')),
      GoRoute(path: '/together/groups/:id/outing', builder: (_, s) => TogetherOutingFormScreen(connectionId: s.pathParameters['id']!, group: true, draft: s.extra is OutingDraft ? s.extra! as OutingDraft : const OutingDraft())),
      GoRoute(path: '/together/groups/:id/outings/:outingId/costs', builder: (_, s) => OutingCostsScreen(at: _cost(s))),
      GoRoute(path: '/together/groups/:id/outings/:outingId/costs/new', builder: (_, s) => CostFormScreen(at: _cost(s))),
      GoRoute(path: '/together/groups/:id/outings/:outingId/costs/:expenseId', builder: (_, s) => ExpenseScreen(at: _cost(s), id: s.pathParameters['expenseId']!)),
      GoRoute(path: '/together/groups/:id/outings/:outingId/costs/:expenseId/edit', builder: (_, s) => CostFormScreen(at: _cost(s), id: s.pathParameters['expenseId'])),
      GoRoute(path: '/together/groups/:id/outings/:outingId', builder: (_, s) => TogetherGroupOutingScreen(groupId: s.pathParameters['id']!, outingId: s.pathParameters['outingId']!)),
      GoRoute(path: '/together/groups/:id/chat', builder: (_, s) => TogetherGroupChatScreen(groupId: s.pathParameters['id']!)),
      GoRoute(path: '/together/groups/:id/poll', builder: (_, s) => TogetherPollFormScreen(groupId: s.pathParameters['id']!, draft: s.extra is PollDraft ? s.extra! as PollDraft : null)),
      GoRoute(path: '/together/groups/:id/sharing', builder: (_, s) => TogetherSharingScreen(groupId: s.pathParameters['id']!, group: s.extra is TogetherGroup ? s.extra! as TogetherGroup : null)),
      GoRoute(path: '/together/groups/:id/summary', builder: (_, s) => TogetherSummaryScreen(groupId: s.pathParameters['id']!)),
      GoRoute(path: '/together/groups/:id/ideas', builder: (_, s) => TogetherIdeasScreen(groupId: s.pathParameters['id']!)),
      GoRoute(path: '/together/groups/:id/consult', builder: (_, s) => ConsultFormScreen(groupId: s.pathParameters['id']!, draft: s.extra is ConsultDraft ? s.extra! as ConsultDraft : const ConsultDraft())),
      GoRoute(path: '/together/groups/:id/consults/:consultId', builder: (_, s) => ConsultScreen(key: ValueKey(s.uri.path), groupId: s.pathParameters['id']!, consultId: s.pathParameters['consultId']!)),
      GoRoute(path: '/together/groups/:id/consults/:consultId/libre', builder: (_, s) => FreeRangesScreen(key: ValueKey(s.uri.path), groupId: s.pathParameters['id']!, consultId: s.pathParameters['consultId']!)),
      GoRoute(path: '/together/groups/:id/meet', builder: (_, s) => MeetFormScreen(groupId: s.pathParameters['id'], draft: s.extra is MeetDraft ? s.extra! as MeetDraft : const MeetDraft())),
      GoRoute(path: '/together/groups/:id/meets/:meetId', builder: (_, s) => MeetScreen(key: ValueKey(s.uri.path), groupId: s.pathParameters['id']!, meetId: s.pathParameters['meetId']!)),
      GoRoute(path: '/together/groups/:id/links', builder: (_, s) => GroupLinksScreen(groupId: s.pathParameters['id']!)),
      GoRoute(path: '/together/meet', builder: (_, s) => MeetFormScreen(draft: s.extra is MeetDraft ? s.extra! as MeetDraft : const MeetDraft())),
      GoRoute(path: '/together/join', builder: (_, _) => const JoinGroupScreen()),
      GoRoute(path: '/together/invitations', builder: (_, _) => const TogetherInvitationsScreen()),
      GoRoute(path: '/together/visibility', builder: (_, _) => const TogetherVisibilityScreen()),
      GoRoute(path: '/together/reports', builder: (_, _) => const MyReportsScreen()),
      GoRoute(path: '/together/notifications', builder: (_, _) => const TogetherNotificationsScreen()),
      GoRoute(path: '/together/thread/:id', builder: (_, s) => TogetherThreadScreen(connectionId: s.pathParameters['id']!)),
      GoRoute(path: '/together/thread/:id/outing', builder: (_, s) => TogetherOutingFormScreen(connectionId: s.pathParameters['id']!)),
      // Vague 3 : Freedom Admin et Copilot 3.0.
      GoRoute(path: '/admin', builder: (_, _) => const AdminScreen()),
      GoRoute(path: '/admin/pieces', builder: (_, _) => const PiecesScreen()),
      GoRoute(path: '/admin/pieces/add', builder: (_, s) => PieceFormScreen(pieceId: s.uri.queryParameters['pieceId'], caseId: s.uri.queryParameters['caseId'], slot: s.uri.queryParameters['slot'], label: s.uri.queryParameters['label'])),
      GoRoute(path: '/admin/pieces/:id', builder: (_, s) => PieceScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/admin/cases/:id/deposit', builder: (_, s) => DepositScreen(caseId: s.pathParameters['id']!)),
      GoRoute(path: '/admin/cases/:id/export', builder: (_, s) => CaseExportScreen(caseId: s.pathParameters['id']!)),
      GoRoute(path: '/admin/cases/:id', builder: (_, s) => AdminCaseScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/assistant/settings', builder: (_, _) => const CopilotSettingsScreen()),
      GoRoute(path: '/assistant/briefing', builder: (_, _) => const BriefingScreen()),
      GoRoute(path: '/pass', builder: (_, _) => const PassScreen()),
      GoRoute(path: '/pass/edit', builder: (_, _) => const PassEditorScreen()),
      GoRoute(path: '/pass/share', builder: (_, _) => const PassShareScreen()),
    ],
  );
});

/// Lien périmé ou mal formé : en français, avec une sortie évidente.
class _UnknownPage extends StatelessWidget {
  const _UnknownPage();
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Page introuvable')),
        body: Center(
          child: SingleChildScrollView(
            child: EmptyState(
              icon: Icons.explore_off_rounded,
              title: 'Cette page n’existe pas ou plus',
              body: 'Vos informations sont intactes.',
              action: FilledButton.icon(onPressed: () => context.go('/home'), icon: const Icon(Icons.home_rounded), label: const Text('Revenir à l’accueil')),
            ),
          ),
        ),
      );
}

({String g, String o}) _cost(GoRouterState s) => (g: s.pathParameters['id']!, o: s.pathParameters['outingId']!);
