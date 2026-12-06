/// Metadata supplied by a published tool document.
class WebToolEntry {
  const WebToolEntry({
    required this.id,
    required this.title,
    required this.description,
    this.requiresHost = false,
    this.path,
  });

  final String id;
  final String title;
  final String description;
  final bool requiresHost;
  final String? path;
}
