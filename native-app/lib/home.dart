import 'package:material_ui/material_ui.dart';

import 'catalog.dart';
import 'theme.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  String query = '';

  void _open(ToolEntry t) => Navigator.of(context).push(MaterialPageRoute(builder: t.builder, settings: RouteSettings(name: t.id)));

  @override
  Widget build(BuildContext context) {
    final q = query.trim().toLowerCase();
    final matches = q.isEmpty
        ? null
        : allTools.where((e) => '${e.$2.name} ${e.$2.blurb} ${e.$1.name}'.toLowerCase().contains(q)).toList();
    return Scaffold(
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1180),
            child: CustomScrollView(slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
                sliver: SliverToBoxAdapter(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          gradient: const LinearGradient(colors: [OmniColors.accent, Color(0xFF06B6D4)]),
                        ),
                        child: const Icon(Icons.blur_on_rounded, color: Colors.white),
                      ),
                      const SizedBox(width: 12),
                      Text('Omni Suite', style: Theme.of(context).textTheme.headlineMedium),
                    ]),
                    const SizedBox(height: 6),
                    const Text('Every tool runs on this device, offline. Nothing is uploaded.', style: TextStyle(color: OmniColors.ink2, fontSize: 15)),
                    const SizedBox(height: 16),
                    TextField(
                      key: const Key('search'),
                      onChanged: (v) => setState(() => query = v),
                      decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Search tools'),
                    ),
                  ]),
                ),
              ),
              if (matches != null)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                  sliver: SliverList.list(children: [
                    if (matches.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('No tool matches that yet.', style: TextStyle(color: OmniColors.muted))),
                    for (final m in matches) _ToolTile(studio: m.$1, tool: m.$2, onTap: () => _open(m.$2)),
                  ]),
                )
              else ...[
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                  sliver: SliverLayoutBuilder(builder: (context, c) {
                    final cols = c.crossAxisExtent > 980 ? 3 : (c.crossAxisExtent > 640 ? 2 : 1);
                    return SliverGrid(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, mainAxisSpacing: 16, crossAxisSpacing: 16, mainAxisExtent: 340),
                      delegate: SliverChildBuilderDelegate((context, i) => _StudioCard(studio: studios[i], onOpen: _open), childCount: studios.length),
                    );
                  }),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                  sliver: SliverToBoxAdapter(child: _UpcomingCard()),
                ),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

class _StudioCard extends StatelessWidget {
  const _StudioCard({required this.studio, required this.onOpen});
  final Studio studio;
  final void Function(ToolEntry) onOpen;

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          height: 6,
          decoration: BoxDecoration(gradient: LinearGradient(colors: [studio.c1, studio.c2])),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
          child: Row(children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: studio.c1.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
              child: Icon(studio.icon, color: studio.c1),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(studio.name, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontSize: 18)),
                Text(studio.blurb, style: const TextStyle(color: OmniColors.muted, fontSize: 13)),
              ]),
            ),
          ]),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            physics: const ClampingScrollPhysics(),
            children: [for (final t in studio.tools) _ToolTile(studio: studio, tool: t, onTap: () => onOpen(t), dense: true)],
          ),
        ),
      ]),
    );
  }
}

class _ToolTile extends StatelessWidget {
  const _ToolTile({required this.studio, required this.tool, required this.onTap, this.dense = false});
  final Studio studio;
  final ToolEntry tool;
  final VoidCallback onTap;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      key: Key('tool-${tool.id}'),
      dense: dense,
      onTap: onTap,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      leading: Icon(tool.icon, color: studio.c1),
      title: Text(tool.name, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(tool.blurb, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: const Icon(Icons.chevron_right_rounded, color: OmniColors.muted),
    );
  }
}

class _UpcomingCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Being rebuilt next', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          const Text('These studios from the web version are on their way to the native app.', style: TextStyle(color: OmniColors.muted)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [for (final s in upcomingStudios) Chip(label: Text(s))]),
        ]),
      ),
    );
  }
}
