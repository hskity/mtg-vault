class NamedCollection {
  const NamedCollection(this.id, this.name);
  final int id;
  final String name;
  factory NamedCollection.fromRow(Map<String, Object?> row) =>
      NamedCollection(row['id'] as int, row['name'] as String);
}
