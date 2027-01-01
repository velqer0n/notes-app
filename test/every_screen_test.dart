import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/makers.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/ui/ages/ages_screen.dart';
import 'package:notty/ui/ages/prove.dart';
import 'package:notty/ui/ages/unsure_screen.dart';
import 'package:notty/ui/home_blocks.dart';
import 'package:notty/ui/manga/chapters_order.dart';
import 'package:notty/ui/menus.dart';
import 'package:notty/ui/pc_files_screen.dart';
import 'package:notty/ui/poster_offers.dart';
import 'package:notty/ui/screens/backups_screen.dart';
import 'package:notty/ui/screens/calendar_screen.dart';
import 'package:notty/ui/screens/compare_screen.dart';
import 'package:notty/ui/screens/criteria_settings_screen.dart';
import 'package:notty/ui/screens/day_log_screen.dart';
import 'package:notty/ui/screens/day_screen.dart';
import 'package:notty/ui/screens/drawer_settings_screen.dart';
import 'package:notty/ui/screens/exports_screen.dart';
import 'package:notty/ui/screens/folder_screen.dart';
import 'package:notty/ui/screens/folders_screen.dart';
import 'package:notty/ui/screens/graph_screen.dart';
import 'package:notty/ui/screens/history_screen.dart';
import 'package:notty/ui/screens/list_screen.dart';
import 'package:notty/ui/screens/makers_screen.dart';
import 'package:notty/ui/screens/net_screen.dart';
import 'package:notty/ui/screens/own_templates_screen.dart';
import 'package:notty/ui/screens/parts_screen.dart';
import 'package:notty/ui/screens/place_screen.dart';
import 'package:notty/ui/screens/reading_stats_screen.dart';
import 'package:notty/ui/screens/recent_screen.dart';
import 'package:notty/ui/screens/search_screen.dart';
import 'package:notty/ui/screens/settings_screen.dart';
import 'package:notty/ui/screens/share_card_screen.dart';
import 'package:notty/ui/screens/shelf_screen.dart';
import 'package:notty/ui/screens/slow_screen.dart';
import 'package:notty/ui/screens/stats_screen.dart';
import 'package:notty/ui/screens/tidy_screen.dart';
import 'package:notty/ui/screens/timeline_screen.dart';
import 'package:notty/ui/screens/translator_screen.dart';
import 'package:notty/ui/screens/trash_screen.dart';
import 'package:notty/ui/screens/tree_screen.dart';
import 'package:notty/ui/screens/watch_calendar_screen.dart';
import 'package:notty/ui/screens/year_screen.dart';
import 'package:notty/ui/story/voices_screen.dart';
import 'package:notty/ui/story/words_screen.dart';
import 'package:notty/ui/trash_filter_ui.dart';
import 'package:notty/ui/who/who_screen.dart';
import 'package:notty/ui/widgets/gallery_home.dart';
import 'package:notty/ui/widgets/similar_media.dart';
import 'package:notty/ui/widgets/work_bar.dart';

import 'every_screen.dart';

void main() {
  testWidgets('every screen: nothing breaks and nothing hidden is told', (
    tester,
  ) async {
    await visitAll(tester, (notes) {
      final title = notes.firstWhere((n) => n.template?.id == 'title');
      final person = notes.firstWhere((n) => n.template?.id == 'character');
      return {
        'папка': () => FolderScreen(folderId: title.parentId),
        'возраст': () => const AgesScreen(),
        'не уверен': () => const UnsureScreen(),
        'что спрашивать': () => const AskAtScreen(),
        'блоки главной': () => const HomeBlocksScreen(),
        'быстрые кнопки': () => const QuickButtonsScreen(),
        for (final m in OwnMenu.values) m.title: () => MenuOrderScreen(m),
        'с компьютера': () => const PcFilesScreen(),
        'постеры': () => const PosterOffersScreen(),
        'копии': () => const BackupsScreen(),
        'календарь': () => const CalendarScreen(),
        'сравнение': () => CompareScreen(ids: [title.id, person.id]),
        'критерии': () => const CriteriaSettingsScreen(),
        'журнал дня': () => const DayLogScreen(),
        'день': () => const DayScreen(),
        'меню слева': () => const DrawerSettingsScreen(),
        'что создавать': () => const CreateSettingsScreen(),
        'выгруженное': () => const ExportsScreen(),
        'папки': () => const FoldersScreen(),
        'граф': () => const GraphScreen(),
        'граф тайтла': () => GraphScreen(centerId: title.id),
        'история': () => HistoryScreen(nodeId: title.id),
        'все заметки': () => const ListScreen(kind: ListKind.allNotes),
        'избранное': () => const ListScreen(kind: ListKind.favorites),
        'тайтлы': () =>
            const ListScreen(kind: ListKind.template, template: 'title'),
        'персонажи': () =>
            const ListScreen(kind: ListKind.template, template: 'character'),
        'сеть': () => const NetScreen(),
        'свои шаблоны': () => const OwnTemplatesScreen(),
        'части': () => const PartsScreen(),
        'место': () => const PlaceScreen(),
        'что прочитано': () => const ReadingStatsScreen(),
        'недавнее': () => const RecentScreen(),
        'поиск': () => const SearchScreen(),
        'поиск запертого': () => const SearchScreen(query: shutWord),
        'поиск взрослого': () => const SearchScreen(query: agedWord),
        'настройки': () => const SettingsScreen(),
        for (final s in SettingsSection.values)
          s.label: () => SettingsScreen(section: s),
        'карточка': () => ShareCardScreen(nodeId: person.id),
        'полка': () => const ShelfScreen(),
        'где притормаживает': () => const SlowScreen(),
        'студии и авторы': () => const MakersScreen(),
        for (final r in MakerRole.values)
          'студия ${r.name}': () => MakerScreen(role: r, makerKey: 'нет'),
        'порядок глав': () => ChaptersOrderScreen(nodeId: title.id),
        'статистика': () => const StatsScreen(),
        'разобрать': () => const TidyScreen(),
        'хронология': () => const TimelineScreen(),
        'переводчик': () => const TranslatorScreen(),
        'корзина': () => const TrashScreen(),
        'правила корзины': () => const TrashRulesScreen(),
        'древо': () => const TreeScreen(),
        'древо персонажа': () => TreeScreen(focusId: person.id),
        'календарь просмотра': () => const WatchCalendarScreen(),
        'итоги года': () => const YearScreen(),
        'голоса': () => const VoicesScreen(),
        'слова': () => const WordsScreen(),
        'кто на фото': () => const WhoScreen(),
        'корзина галереи': () => const MediaTrashScreen(),
        'похожие': () => const SimilarScreen(),
        'работа': () => const WorkScreen(),
      };
    });
  });
}
