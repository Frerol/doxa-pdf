// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'library_database.dart';

// ignore_for_file: type=lint
class $DocumentsTable extends Documents
    with TableInfo<$DocumentsTable, DocumentRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DocumentsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _identityMeta = const VerificationMeta(
    'identity',
  );
  @override
  late final GeneratedColumn<String> identity = GeneratedColumn<String>(
    'identity',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('UNIQUE'),
  );
  static const VerificationMeta _uriMeta = const VerificationMeta('uri');
  @override
  late final GeneratedColumn<String> uri = GeneratedColumn<String>(
    'uri',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _displayNameMeta = const VerificationMeta(
    'displayName',
  );
  @override
  late final GeneratedColumn<String> displayName = GeneratedColumn<String>(
    'display_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _pageCountMeta = const VerificationMeta(
    'pageCount',
  );
  @override
  late final GeneratedColumn<int> pageCount = GeneratedColumn<int>(
    'page_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _pageMeta = const VerificationMeta('page');
  @override
  late final GeneratedColumn<int> page = GeneratedColumn<int>(
    'page',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _pageXMeta = const VerificationMeta('pageX');
  @override
  late final GeneratedColumn<double> pageX = GeneratedColumn<double>(
    'page_x',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _pageYMeta = const VerificationMeta('pageY');
  @override
  late final GeneratedColumn<double> pageY = GeneratedColumn<double>(
    'page_y',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _zoomMeta = const VerificationMeta('zoom');
  @override
  late final GeneratedColumn<double> zoom = GeneratedColumn<double>(
    'zoom',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  static const VerificationMeta _rightToLeftMeta = const VerificationMeta(
    'rightToLeft',
  );
  @override
  late final GeneratedColumn<bool> rightToLeft = GeneratedColumn<bool>(
    'right_to_left',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("right_to_left" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _favoriteMeta = const VerificationMeta(
    'favorite',
  );
  @override
  late final GeneratedColumn<bool> favorite = GeneratedColumn<bool>(
    'favorite',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("favorite" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _autosaveMeta = const VerificationMeta(
    'autosave',
  );
  @override
  late final GeneratedColumn<bool> autosave = GeneratedColumn<bool>(
    'autosave',
    aliasedName,
    true,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("autosave" IN (0, 1))',
    ),
  );
  static const VerificationMeta _inRecentsMeta = const VerificationMeta(
    'inRecents',
  );
  @override
  late final GeneratedColumn<bool> inRecents = GeneratedColumn<bool>(
    'in_recents',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("in_recents" IN (0, 1))',
    ),
    defaultValue: const Constant(true),
  );
  static const VerificationMeta _lastOpenedAtMeta = const VerificationMeta(
    'lastOpenedAt',
  );
  @override
  late final GeneratedColumn<DateTime> lastOpenedAt = GeneratedColumn<DateTime>(
    'last_opened_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    identity,
    uri,
    displayName,
    pageCount,
    page,
    pageX,
    pageY,
    zoom,
    rightToLeft,
    favorite,
    autosave,
    inRecents,
    lastOpenedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'documents';
  @override
  VerificationContext validateIntegrity(
    Insertable<DocumentRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('identity')) {
      context.handle(
        _identityMeta,
        identity.isAcceptableOrUnknown(data['identity']!, _identityMeta),
      );
    } else if (isInserting) {
      context.missing(_identityMeta);
    }
    if (data.containsKey('uri')) {
      context.handle(
        _uriMeta,
        uri.isAcceptableOrUnknown(data['uri']!, _uriMeta),
      );
    }
    if (data.containsKey('display_name')) {
      context.handle(
        _displayNameMeta,
        displayName.isAcceptableOrUnknown(
          data['display_name']!,
          _displayNameMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_displayNameMeta);
    }
    if (data.containsKey('page_count')) {
      context.handle(
        _pageCountMeta,
        pageCount.isAcceptableOrUnknown(data['page_count']!, _pageCountMeta),
      );
    }
    if (data.containsKey('page')) {
      context.handle(
        _pageMeta,
        page.isAcceptableOrUnknown(data['page']!, _pageMeta),
      );
    }
    if (data.containsKey('page_x')) {
      context.handle(
        _pageXMeta,
        pageX.isAcceptableOrUnknown(data['page_x']!, _pageXMeta),
      );
    }
    if (data.containsKey('page_y')) {
      context.handle(
        _pageYMeta,
        pageY.isAcceptableOrUnknown(data['page_y']!, _pageYMeta),
      );
    }
    if (data.containsKey('zoom')) {
      context.handle(
        _zoomMeta,
        zoom.isAcceptableOrUnknown(data['zoom']!, _zoomMeta),
      );
    }
    if (data.containsKey('right_to_left')) {
      context.handle(
        _rightToLeftMeta,
        rightToLeft.isAcceptableOrUnknown(
          data['right_to_left']!,
          _rightToLeftMeta,
        ),
      );
    }
    if (data.containsKey('favorite')) {
      context.handle(
        _favoriteMeta,
        favorite.isAcceptableOrUnknown(data['favorite']!, _favoriteMeta),
      );
    }
    if (data.containsKey('autosave')) {
      context.handle(
        _autosaveMeta,
        autosave.isAcceptableOrUnknown(data['autosave']!, _autosaveMeta),
      );
    }
    if (data.containsKey('in_recents')) {
      context.handle(
        _inRecentsMeta,
        inRecents.isAcceptableOrUnknown(data['in_recents']!, _inRecentsMeta),
      );
    }
    if (data.containsKey('last_opened_at')) {
      context.handle(
        _lastOpenedAtMeta,
        lastOpenedAt.isAcceptableOrUnknown(
          data['last_opened_at']!,
          _lastOpenedAtMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_lastOpenedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  DocumentRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DocumentRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      identity: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}identity'],
      )!,
      uri: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}uri'],
      ),
      displayName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}display_name'],
      )!,
      pageCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}page_count'],
      )!,
      page: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}page'],
      )!,
      pageX: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}page_x'],
      )!,
      pageY: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}page_y'],
      )!,
      zoom: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}zoom'],
      )!,
      rightToLeft: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}right_to_left'],
      )!,
      favorite: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}favorite'],
      )!,
      autosave: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}autosave'],
      ),
      inRecents: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}in_recents'],
      )!,
      lastOpenedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}last_opened_at'],
      )!,
    );
  }

  @override
  $DocumentsTable createAlias(String alias) {
    return $DocumentsTable(attachedDatabase, alias);
  }
}

class DocumentRow extends DataClass implements Insertable<DocumentRow> {
  final int id;

  /// See `documentIdentity`.
  final String identity;

  /// Where to reopen the file: a `content:` URI with a persisted grant on
  /// Android, or a `file:` URI. Null when the file cannot be reopened
  /// (a shared file without a persistable grant).
  final String? uri;
  final String displayName;

  /// Zero until the document has been opened once.
  final int pageCount;

  /// Reading position: a zero-based page and a point of it, as fractions
  /// of the page size, plus the zoom (see `ReadingState`).
  final int page;
  final double pageX;
  final double pageY;
  final double zoom;

  /// Right-to-left page order is per document (FR-VIEW-019).
  final bool rightToLeft;
  final bool favorite;

  /// Whether annotations are saved into the file on their own (FR-SAVE-001,
  /// #279); null follows the app's setting.
  final bool? autosave;

  /// False once the user removes the document from recents. The row stays,
  /// so its reading state comes back if the file is opened again.
  final bool inRecents;
  final DateTime lastOpenedAt;
  const DocumentRow({
    required this.id,
    required this.identity,
    this.uri,
    required this.displayName,
    required this.pageCount,
    required this.page,
    required this.pageX,
    required this.pageY,
    required this.zoom,
    required this.rightToLeft,
    required this.favorite,
    this.autosave,
    required this.inRecents,
    required this.lastOpenedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['identity'] = Variable<String>(identity);
    if (!nullToAbsent || uri != null) {
      map['uri'] = Variable<String>(uri);
    }
    map['display_name'] = Variable<String>(displayName);
    map['page_count'] = Variable<int>(pageCount);
    map['page'] = Variable<int>(page);
    map['page_x'] = Variable<double>(pageX);
    map['page_y'] = Variable<double>(pageY);
    map['zoom'] = Variable<double>(zoom);
    map['right_to_left'] = Variable<bool>(rightToLeft);
    map['favorite'] = Variable<bool>(favorite);
    if (!nullToAbsent || autosave != null) {
      map['autosave'] = Variable<bool>(autosave);
    }
    map['in_recents'] = Variable<bool>(inRecents);
    map['last_opened_at'] = Variable<DateTime>(lastOpenedAt);
    return map;
  }

  DocumentsCompanion toCompanion(bool nullToAbsent) {
    return DocumentsCompanion(
      id: Value(id),
      identity: Value(identity),
      uri: uri == null && nullToAbsent ? const Value.absent() : Value(uri),
      displayName: Value(displayName),
      pageCount: Value(pageCount),
      page: Value(page),
      pageX: Value(pageX),
      pageY: Value(pageY),
      zoom: Value(zoom),
      rightToLeft: Value(rightToLeft),
      favorite: Value(favorite),
      autosave: autosave == null && nullToAbsent
          ? const Value.absent()
          : Value(autosave),
      inRecents: Value(inRecents),
      lastOpenedAt: Value(lastOpenedAt),
    );
  }

  factory DocumentRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DocumentRow(
      id: serializer.fromJson<int>(json['id']),
      identity: serializer.fromJson<String>(json['identity']),
      uri: serializer.fromJson<String?>(json['uri']),
      displayName: serializer.fromJson<String>(json['displayName']),
      pageCount: serializer.fromJson<int>(json['pageCount']),
      page: serializer.fromJson<int>(json['page']),
      pageX: serializer.fromJson<double>(json['pageX']),
      pageY: serializer.fromJson<double>(json['pageY']),
      zoom: serializer.fromJson<double>(json['zoom']),
      rightToLeft: serializer.fromJson<bool>(json['rightToLeft']),
      favorite: serializer.fromJson<bool>(json['favorite']),
      autosave: serializer.fromJson<bool?>(json['autosave']),
      inRecents: serializer.fromJson<bool>(json['inRecents']),
      lastOpenedAt: serializer.fromJson<DateTime>(json['lastOpenedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'identity': serializer.toJson<String>(identity),
      'uri': serializer.toJson<String?>(uri),
      'displayName': serializer.toJson<String>(displayName),
      'pageCount': serializer.toJson<int>(pageCount),
      'page': serializer.toJson<int>(page),
      'pageX': serializer.toJson<double>(pageX),
      'pageY': serializer.toJson<double>(pageY),
      'zoom': serializer.toJson<double>(zoom),
      'rightToLeft': serializer.toJson<bool>(rightToLeft),
      'favorite': serializer.toJson<bool>(favorite),
      'autosave': serializer.toJson<bool?>(autosave),
      'inRecents': serializer.toJson<bool>(inRecents),
      'lastOpenedAt': serializer.toJson<DateTime>(lastOpenedAt),
    };
  }

  DocumentRow copyWith({
    int? id,
    String? identity,
    Value<String?> uri = const Value.absent(),
    String? displayName,
    int? pageCount,
    int? page,
    double? pageX,
    double? pageY,
    double? zoom,
    bool? rightToLeft,
    bool? favorite,
    Value<bool?> autosave = const Value.absent(),
    bool? inRecents,
    DateTime? lastOpenedAt,
  }) => DocumentRow(
    id: id ?? this.id,
    identity: identity ?? this.identity,
    uri: uri.present ? uri.value : this.uri,
    displayName: displayName ?? this.displayName,
    pageCount: pageCount ?? this.pageCount,
    page: page ?? this.page,
    pageX: pageX ?? this.pageX,
    pageY: pageY ?? this.pageY,
    zoom: zoom ?? this.zoom,
    rightToLeft: rightToLeft ?? this.rightToLeft,
    favorite: favorite ?? this.favorite,
    autosave: autosave.present ? autosave.value : this.autosave,
    inRecents: inRecents ?? this.inRecents,
    lastOpenedAt: lastOpenedAt ?? this.lastOpenedAt,
  );
  DocumentRow copyWithCompanion(DocumentsCompanion data) {
    return DocumentRow(
      id: data.id.present ? data.id.value : this.id,
      identity: data.identity.present ? data.identity.value : this.identity,
      uri: data.uri.present ? data.uri.value : this.uri,
      displayName: data.displayName.present
          ? data.displayName.value
          : this.displayName,
      pageCount: data.pageCount.present ? data.pageCount.value : this.pageCount,
      page: data.page.present ? data.page.value : this.page,
      pageX: data.pageX.present ? data.pageX.value : this.pageX,
      pageY: data.pageY.present ? data.pageY.value : this.pageY,
      zoom: data.zoom.present ? data.zoom.value : this.zoom,
      rightToLeft: data.rightToLeft.present
          ? data.rightToLeft.value
          : this.rightToLeft,
      favorite: data.favorite.present ? data.favorite.value : this.favorite,
      autosave: data.autosave.present ? data.autosave.value : this.autosave,
      inRecents: data.inRecents.present ? data.inRecents.value : this.inRecents,
      lastOpenedAt: data.lastOpenedAt.present
          ? data.lastOpenedAt.value
          : this.lastOpenedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DocumentRow(')
          ..write('id: $id, ')
          ..write('identity: $identity, ')
          ..write('uri: $uri, ')
          ..write('displayName: $displayName, ')
          ..write('pageCount: $pageCount, ')
          ..write('page: $page, ')
          ..write('pageX: $pageX, ')
          ..write('pageY: $pageY, ')
          ..write('zoom: $zoom, ')
          ..write('rightToLeft: $rightToLeft, ')
          ..write('favorite: $favorite, ')
          ..write('autosave: $autosave, ')
          ..write('inRecents: $inRecents, ')
          ..write('lastOpenedAt: $lastOpenedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    identity,
    uri,
    displayName,
    pageCount,
    page,
    pageX,
    pageY,
    zoom,
    rightToLeft,
    favorite,
    autosave,
    inRecents,
    lastOpenedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DocumentRow &&
          other.id == this.id &&
          other.identity == this.identity &&
          other.uri == this.uri &&
          other.displayName == this.displayName &&
          other.pageCount == this.pageCount &&
          other.page == this.page &&
          other.pageX == this.pageX &&
          other.pageY == this.pageY &&
          other.zoom == this.zoom &&
          other.rightToLeft == this.rightToLeft &&
          other.favorite == this.favorite &&
          other.autosave == this.autosave &&
          other.inRecents == this.inRecents &&
          other.lastOpenedAt == this.lastOpenedAt);
}

class DocumentsCompanion extends UpdateCompanion<DocumentRow> {
  final Value<int> id;
  final Value<String> identity;
  final Value<String?> uri;
  final Value<String> displayName;
  final Value<int> pageCount;
  final Value<int> page;
  final Value<double> pageX;
  final Value<double> pageY;
  final Value<double> zoom;
  final Value<bool> rightToLeft;
  final Value<bool> favorite;
  final Value<bool?> autosave;
  final Value<bool> inRecents;
  final Value<DateTime> lastOpenedAt;
  const DocumentsCompanion({
    this.id = const Value.absent(),
    this.identity = const Value.absent(),
    this.uri = const Value.absent(),
    this.displayName = const Value.absent(),
    this.pageCount = const Value.absent(),
    this.page = const Value.absent(),
    this.pageX = const Value.absent(),
    this.pageY = const Value.absent(),
    this.zoom = const Value.absent(),
    this.rightToLeft = const Value.absent(),
    this.favorite = const Value.absent(),
    this.autosave = const Value.absent(),
    this.inRecents = const Value.absent(),
    this.lastOpenedAt = const Value.absent(),
  });
  DocumentsCompanion.insert({
    this.id = const Value.absent(),
    required String identity,
    this.uri = const Value.absent(),
    required String displayName,
    this.pageCount = const Value.absent(),
    this.page = const Value.absent(),
    this.pageX = const Value.absent(),
    this.pageY = const Value.absent(),
    this.zoom = const Value.absent(),
    this.rightToLeft = const Value.absent(),
    this.favorite = const Value.absent(),
    this.autosave = const Value.absent(),
    this.inRecents = const Value.absent(),
    required DateTime lastOpenedAt,
  }) : identity = Value(identity),
       displayName = Value(displayName),
       lastOpenedAt = Value(lastOpenedAt);
  static Insertable<DocumentRow> custom({
    Expression<int>? id,
    Expression<String>? identity,
    Expression<String>? uri,
    Expression<String>? displayName,
    Expression<int>? pageCount,
    Expression<int>? page,
    Expression<double>? pageX,
    Expression<double>? pageY,
    Expression<double>? zoom,
    Expression<bool>? rightToLeft,
    Expression<bool>? favorite,
    Expression<bool>? autosave,
    Expression<bool>? inRecents,
    Expression<DateTime>? lastOpenedAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (identity != null) 'identity': identity,
      if (uri != null) 'uri': uri,
      if (displayName != null) 'display_name': displayName,
      if (pageCount != null) 'page_count': pageCount,
      if (page != null) 'page': page,
      if (pageX != null) 'page_x': pageX,
      if (pageY != null) 'page_y': pageY,
      if (zoom != null) 'zoom': zoom,
      if (rightToLeft != null) 'right_to_left': rightToLeft,
      if (favorite != null) 'favorite': favorite,
      if (autosave != null) 'autosave': autosave,
      if (inRecents != null) 'in_recents': inRecents,
      if (lastOpenedAt != null) 'last_opened_at': lastOpenedAt,
    });
  }

  DocumentsCompanion copyWith({
    Value<int>? id,
    Value<String>? identity,
    Value<String?>? uri,
    Value<String>? displayName,
    Value<int>? pageCount,
    Value<int>? page,
    Value<double>? pageX,
    Value<double>? pageY,
    Value<double>? zoom,
    Value<bool>? rightToLeft,
    Value<bool>? favorite,
    Value<bool?>? autosave,
    Value<bool>? inRecents,
    Value<DateTime>? lastOpenedAt,
  }) {
    return DocumentsCompanion(
      id: id ?? this.id,
      identity: identity ?? this.identity,
      uri: uri ?? this.uri,
      displayName: displayName ?? this.displayName,
      pageCount: pageCount ?? this.pageCount,
      page: page ?? this.page,
      pageX: pageX ?? this.pageX,
      pageY: pageY ?? this.pageY,
      zoom: zoom ?? this.zoom,
      rightToLeft: rightToLeft ?? this.rightToLeft,
      favorite: favorite ?? this.favorite,
      autosave: autosave ?? this.autosave,
      inRecents: inRecents ?? this.inRecents,
      lastOpenedAt: lastOpenedAt ?? this.lastOpenedAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (identity.present) {
      map['identity'] = Variable<String>(identity.value);
    }
    if (uri.present) {
      map['uri'] = Variable<String>(uri.value);
    }
    if (displayName.present) {
      map['display_name'] = Variable<String>(displayName.value);
    }
    if (pageCount.present) {
      map['page_count'] = Variable<int>(pageCount.value);
    }
    if (page.present) {
      map['page'] = Variable<int>(page.value);
    }
    if (pageX.present) {
      map['page_x'] = Variable<double>(pageX.value);
    }
    if (pageY.present) {
      map['page_y'] = Variable<double>(pageY.value);
    }
    if (zoom.present) {
      map['zoom'] = Variable<double>(zoom.value);
    }
    if (rightToLeft.present) {
      map['right_to_left'] = Variable<bool>(rightToLeft.value);
    }
    if (favorite.present) {
      map['favorite'] = Variable<bool>(favorite.value);
    }
    if (autosave.present) {
      map['autosave'] = Variable<bool>(autosave.value);
    }
    if (inRecents.present) {
      map['in_recents'] = Variable<bool>(inRecents.value);
    }
    if (lastOpenedAt.present) {
      map['last_opened_at'] = Variable<DateTime>(lastOpenedAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DocumentsCompanion(')
          ..write('id: $id, ')
          ..write('identity: $identity, ')
          ..write('uri: $uri, ')
          ..write('displayName: $displayName, ')
          ..write('pageCount: $pageCount, ')
          ..write('page: $page, ')
          ..write('pageX: $pageX, ')
          ..write('pageY: $pageY, ')
          ..write('zoom: $zoom, ')
          ..write('rightToLeft: $rightToLeft, ')
          ..write('favorite: $favorite, ')
          ..write('autosave: $autosave, ')
          ..write('inRecents: $inRecents, ')
          ..write('lastOpenedAt: $lastOpenedAt')
          ..write(')'))
        .toString();
  }
}

class $FoldersTable extends Folders
    with TableInfo<$FoldersTable, LibraryFolderRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $FoldersTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _treeUriMeta = const VerificationMeta(
    'treeUri',
  );
  @override
  late final GeneratedColumn<String> treeUri = GeneratedColumn<String>(
    'tree_uri',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('UNIQUE'),
  );
  static const VerificationMeta _displayNameMeta = const VerificationMeta(
    'displayName',
  );
  @override
  late final GeneratedColumn<String> displayName = GeneratedColumn<String>(
    'display_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _addedAtMeta = const VerificationMeta(
    'addedAt',
  );
  @override
  late final GeneratedColumn<DateTime> addedAt = GeneratedColumn<DateTime>(
    'added_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, treeUri, displayName, addedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'library_folders';
  @override
  VerificationContext validateIntegrity(
    Insertable<LibraryFolderRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('tree_uri')) {
      context.handle(
        _treeUriMeta,
        treeUri.isAcceptableOrUnknown(data['tree_uri']!, _treeUriMeta),
      );
    } else if (isInserting) {
      context.missing(_treeUriMeta);
    }
    if (data.containsKey('display_name')) {
      context.handle(
        _displayNameMeta,
        displayName.isAcceptableOrUnknown(
          data['display_name']!,
          _displayNameMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_displayNameMeta);
    }
    if (data.containsKey('added_at')) {
      context.handle(
        _addedAtMeta,
        addedAt.isAcceptableOrUnknown(data['added_at']!, _addedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_addedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  LibraryFolderRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LibraryFolderRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      treeUri: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tree_uri'],
      )!,
      displayName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}display_name'],
      )!,
      addedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}added_at'],
      )!,
    );
  }

  @override
  $FoldersTable createAlias(String alias) {
    return $FoldersTable(attachedDatabase, alias);
  }
}

class LibraryFolderRow extends DataClass
    implements Insertable<LibraryFolderRow> {
  final int id;

  /// The tree URI the folder picker returned.
  final String treeUri;
  final String displayName;
  final DateTime addedAt;
  const LibraryFolderRow({
    required this.id,
    required this.treeUri,
    required this.displayName,
    required this.addedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['tree_uri'] = Variable<String>(treeUri);
    map['display_name'] = Variable<String>(displayName);
    map['added_at'] = Variable<DateTime>(addedAt);
    return map;
  }

  FoldersCompanion toCompanion(bool nullToAbsent) {
    return FoldersCompanion(
      id: Value(id),
      treeUri: Value(treeUri),
      displayName: Value(displayName),
      addedAt: Value(addedAt),
    );
  }

  factory LibraryFolderRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LibraryFolderRow(
      id: serializer.fromJson<int>(json['id']),
      treeUri: serializer.fromJson<String>(json['treeUri']),
      displayName: serializer.fromJson<String>(json['displayName']),
      addedAt: serializer.fromJson<DateTime>(json['addedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'treeUri': serializer.toJson<String>(treeUri),
      'displayName': serializer.toJson<String>(displayName),
      'addedAt': serializer.toJson<DateTime>(addedAt),
    };
  }

  LibraryFolderRow copyWith({
    int? id,
    String? treeUri,
    String? displayName,
    DateTime? addedAt,
  }) => LibraryFolderRow(
    id: id ?? this.id,
    treeUri: treeUri ?? this.treeUri,
    displayName: displayName ?? this.displayName,
    addedAt: addedAt ?? this.addedAt,
  );
  LibraryFolderRow copyWithCompanion(FoldersCompanion data) {
    return LibraryFolderRow(
      id: data.id.present ? data.id.value : this.id,
      treeUri: data.treeUri.present ? data.treeUri.value : this.treeUri,
      displayName: data.displayName.present
          ? data.displayName.value
          : this.displayName,
      addedAt: data.addedAt.present ? data.addedAt.value : this.addedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LibraryFolderRow(')
          ..write('id: $id, ')
          ..write('treeUri: $treeUri, ')
          ..write('displayName: $displayName, ')
          ..write('addedAt: $addedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, treeUri, displayName, addedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LibraryFolderRow &&
          other.id == this.id &&
          other.treeUri == this.treeUri &&
          other.displayName == this.displayName &&
          other.addedAt == this.addedAt);
}

class FoldersCompanion extends UpdateCompanion<LibraryFolderRow> {
  final Value<int> id;
  final Value<String> treeUri;
  final Value<String> displayName;
  final Value<DateTime> addedAt;
  const FoldersCompanion({
    this.id = const Value.absent(),
    this.treeUri = const Value.absent(),
    this.displayName = const Value.absent(),
    this.addedAt = const Value.absent(),
  });
  FoldersCompanion.insert({
    this.id = const Value.absent(),
    required String treeUri,
    required String displayName,
    required DateTime addedAt,
  }) : treeUri = Value(treeUri),
       displayName = Value(displayName),
       addedAt = Value(addedAt);
  static Insertable<LibraryFolderRow> custom({
    Expression<int>? id,
    Expression<String>? treeUri,
    Expression<String>? displayName,
    Expression<DateTime>? addedAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (treeUri != null) 'tree_uri': treeUri,
      if (displayName != null) 'display_name': displayName,
      if (addedAt != null) 'added_at': addedAt,
    });
  }

  FoldersCompanion copyWith({
    Value<int>? id,
    Value<String>? treeUri,
    Value<String>? displayName,
    Value<DateTime>? addedAt,
  }) {
    return FoldersCompanion(
      id: id ?? this.id,
      treeUri: treeUri ?? this.treeUri,
      displayName: displayName ?? this.displayName,
      addedAt: addedAt ?? this.addedAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (treeUri.present) {
      map['tree_uri'] = Variable<String>(treeUri.value);
    }
    if (displayName.present) {
      map['display_name'] = Variable<String>(displayName.value);
    }
    if (addedAt.present) {
      map['added_at'] = Variable<DateTime>(addedAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('FoldersCompanion(')
          ..write('id: $id, ')
          ..write('treeUri: $treeUri, ')
          ..write('displayName: $displayName, ')
          ..write('addedAt: $addedAt')
          ..write(')'))
        .toString();
  }
}

class $OpenTabsTable extends OpenTabs
    with TableInfo<$OpenTabsTable, OpenTabRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $OpenTabsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _documentIdMeta = const VerificationMeta(
    'documentId',
  );
  @override
  late final GeneratedColumn<int> documentId = GeneratedColumn<int>(
    'document_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  @override
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _activeMeta = const VerificationMeta('active');
  @override
  late final GeneratedColumn<bool> active = GeneratedColumn<bool>(
    'active',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("active" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [documentId, position, active];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'open_tabs';
  @override
  VerificationContext validateIntegrity(
    Insertable<OpenTabRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('document_id')) {
      context.handle(
        _documentIdMeta,
        documentId.isAcceptableOrUnknown(data['document_id']!, _documentIdMeta),
      );
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    } else if (isInserting) {
      context.missing(_positionMeta);
    }
    if (data.containsKey('active')) {
      context.handle(
        _activeMeta,
        active.isAcceptableOrUnknown(data['active']!, _activeMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {documentId};
  @override
  OpenTabRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return OpenTabRow(
      documentId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}document_id'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
      active: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}active'],
      )!,
    );
  }

  @override
  $OpenTabsTable createAlias(String alias) {
    return $OpenTabsTable(attachedDatabase, alias);
  }
}

class OpenTabRow extends DataClass implements Insertable<OpenTabRow> {
  /// The document's [Documents.id].
  final int documentId;

  /// Left to right, from 0.
  final int position;

  /// The tab that was shown.
  final bool active;
  const OpenTabRow({
    required this.documentId,
    required this.position,
    required this.active,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['document_id'] = Variable<int>(documentId);
    map['position'] = Variable<int>(position);
    map['active'] = Variable<bool>(active);
    return map;
  }

  OpenTabsCompanion toCompanion(bool nullToAbsent) {
    return OpenTabsCompanion(
      documentId: Value(documentId),
      position: Value(position),
      active: Value(active),
    );
  }

  factory OpenTabRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return OpenTabRow(
      documentId: serializer.fromJson<int>(json['documentId']),
      position: serializer.fromJson<int>(json['position']),
      active: serializer.fromJson<bool>(json['active']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'documentId': serializer.toJson<int>(documentId),
      'position': serializer.toJson<int>(position),
      'active': serializer.toJson<bool>(active),
    };
  }

  OpenTabRow copyWith({int? documentId, int? position, bool? active}) =>
      OpenTabRow(
        documentId: documentId ?? this.documentId,
        position: position ?? this.position,
        active: active ?? this.active,
      );
  OpenTabRow copyWithCompanion(OpenTabsCompanion data) {
    return OpenTabRow(
      documentId: data.documentId.present
          ? data.documentId.value
          : this.documentId,
      position: data.position.present ? data.position.value : this.position,
      active: data.active.present ? data.active.value : this.active,
    );
  }

  @override
  String toString() {
    return (StringBuffer('OpenTabRow(')
          ..write('documentId: $documentId, ')
          ..write('position: $position, ')
          ..write('active: $active')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(documentId, position, active);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is OpenTabRow &&
          other.documentId == this.documentId &&
          other.position == this.position &&
          other.active == this.active);
}

class OpenTabsCompanion extends UpdateCompanion<OpenTabRow> {
  final Value<int> documentId;
  final Value<int> position;
  final Value<bool> active;
  const OpenTabsCompanion({
    this.documentId = const Value.absent(),
    this.position = const Value.absent(),
    this.active = const Value.absent(),
  });
  OpenTabsCompanion.insert({
    this.documentId = const Value.absent(),
    required int position,
    this.active = const Value.absent(),
  }) : position = Value(position);
  static Insertable<OpenTabRow> custom({
    Expression<int>? documentId,
    Expression<int>? position,
    Expression<bool>? active,
  }) {
    return RawValuesInsertable({
      if (documentId != null) 'document_id': documentId,
      if (position != null) 'position': position,
      if (active != null) 'active': active,
    });
  }

  OpenTabsCompanion copyWith({
    Value<int>? documentId,
    Value<int>? position,
    Value<bool>? active,
  }) {
    return OpenTabsCompanion(
      documentId: documentId ?? this.documentId,
      position: position ?? this.position,
      active: active ?? this.active,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (documentId.present) {
      map['document_id'] = Variable<int>(documentId.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (active.present) {
      map['active'] = Variable<bool>(active.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('OpenTabsCompanion(')
          ..write('documentId: $documentId, ')
          ..write('position: $position, ')
          ..write('active: $active')
          ..write(')'))
        .toString();
  }
}

class $JournalSessionsTable extends JournalSessions
    with TableInfo<$JournalSessionsTable, JournalSessionRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $JournalSessionsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _documentIdMeta = const VerificationMeta(
    'documentId',
  );
  @override
  late final GeneratedColumn<int> documentId = GeneratedColumn<int>(
    'document_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _locationMeta = const VerificationMeta(
    'location',
  );
  @override
  late final GeneratedColumn<String> location = GeneratedColumn<String>(
    'location',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _baseIdentityMeta = const VerificationMeta(
    'baseIdentity',
  );
  @override
  late final GeneratedColumn<String> baseIdentity = GeneratedColumn<String>(
    'base_identity',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _displayNameMeta = const VerificationMeta(
    'displayName',
  );
  @override
  late final GeneratedColumn<String> displayName = GeneratedColumn<String>(
    'display_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _startedAtMeta = const VerificationMeta(
    'startedAt',
  );
  @override
  late final GeneratedColumn<DateTime> startedAt = GeneratedColumn<DateTime>(
    'started_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _formatMeta = const VerificationMeta('format');
  @override
  late final GeneratedColumn<int> format = GeneratedColumn<int>(
    'format',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  @override
  List<GeneratedColumn> get $columns => [
    documentId,
    location,
    baseIdentity,
    displayName,
    startedAt,
    format,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'journal_sessions';
  @override
  VerificationContext validateIntegrity(
    Insertable<JournalSessionRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('document_id')) {
      context.handle(
        _documentIdMeta,
        documentId.isAcceptableOrUnknown(data['document_id']!, _documentIdMeta),
      );
    }
    if (data.containsKey('location')) {
      context.handle(
        _locationMeta,
        location.isAcceptableOrUnknown(data['location']!, _locationMeta),
      );
    } else if (isInserting) {
      context.missing(_locationMeta);
    }
    if (data.containsKey('base_identity')) {
      context.handle(
        _baseIdentityMeta,
        baseIdentity.isAcceptableOrUnknown(
          data['base_identity']!,
          _baseIdentityMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_baseIdentityMeta);
    }
    if (data.containsKey('display_name')) {
      context.handle(
        _displayNameMeta,
        displayName.isAcceptableOrUnknown(
          data['display_name']!,
          _displayNameMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_displayNameMeta);
    }
    if (data.containsKey('started_at')) {
      context.handle(
        _startedAtMeta,
        startedAt.isAcceptableOrUnknown(data['started_at']!, _startedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_startedAtMeta);
    }
    if (data.containsKey('format')) {
      context.handle(
        _formatMeta,
        format.isAcceptableOrUnknown(data['format']!, _formatMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {documentId};
  @override
  JournalSessionRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return JournalSessionRow(
      documentId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}document_id'],
      )!,
      location: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}location'],
      )!,
      baseIdentity: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}base_identity'],
      )!,
      displayName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}display_name'],
      )!,
      startedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}started_at'],
      )!,
      format: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}format'],
      )!,
    );
  }

  @override
  $JournalSessionsTable createAlias(String alias) {
    return $JournalSessionsTable(attachedDatabase, alias);
  }
}

class JournalSessionRow extends DataClass
    implements Insertable<JournalSessionRow> {
  final int documentId;
  final String location;
  final String baseIdentity;
  final String displayName;
  final DateTime startedAt;
  final int format;
  const JournalSessionRow({
    required this.documentId,
    required this.location,
    required this.baseIdentity,
    required this.displayName,
    required this.startedAt,
    required this.format,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['document_id'] = Variable<int>(documentId);
    map['location'] = Variable<String>(location);
    map['base_identity'] = Variable<String>(baseIdentity);
    map['display_name'] = Variable<String>(displayName);
    map['started_at'] = Variable<DateTime>(startedAt);
    map['format'] = Variable<int>(format);
    return map;
  }

  JournalSessionsCompanion toCompanion(bool nullToAbsent) {
    return JournalSessionsCompanion(
      documentId: Value(documentId),
      location: Value(location),
      baseIdentity: Value(baseIdentity),
      displayName: Value(displayName),
      startedAt: Value(startedAt),
      format: Value(format),
    );
  }

  factory JournalSessionRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return JournalSessionRow(
      documentId: serializer.fromJson<int>(json['documentId']),
      location: serializer.fromJson<String>(json['location']),
      baseIdentity: serializer.fromJson<String>(json['baseIdentity']),
      displayName: serializer.fromJson<String>(json['displayName']),
      startedAt: serializer.fromJson<DateTime>(json['startedAt']),
      format: serializer.fromJson<int>(json['format']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'documentId': serializer.toJson<int>(documentId),
      'location': serializer.toJson<String>(location),
      'baseIdentity': serializer.toJson<String>(baseIdentity),
      'displayName': serializer.toJson<String>(displayName),
      'startedAt': serializer.toJson<DateTime>(startedAt),
      'format': serializer.toJson<int>(format),
    };
  }

  JournalSessionRow copyWith({
    int? documentId,
    String? location,
    String? baseIdentity,
    String? displayName,
    DateTime? startedAt,
    int? format,
  }) => JournalSessionRow(
    documentId: documentId ?? this.documentId,
    location: location ?? this.location,
    baseIdentity: baseIdentity ?? this.baseIdentity,
    displayName: displayName ?? this.displayName,
    startedAt: startedAt ?? this.startedAt,
    format: format ?? this.format,
  );
  JournalSessionRow copyWithCompanion(JournalSessionsCompanion data) {
    return JournalSessionRow(
      documentId: data.documentId.present
          ? data.documentId.value
          : this.documentId,
      location: data.location.present ? data.location.value : this.location,
      baseIdentity: data.baseIdentity.present
          ? data.baseIdentity.value
          : this.baseIdentity,
      displayName: data.displayName.present
          ? data.displayName.value
          : this.displayName,
      startedAt: data.startedAt.present ? data.startedAt.value : this.startedAt,
      format: data.format.present ? data.format.value : this.format,
    );
  }

  @override
  String toString() {
    return (StringBuffer('JournalSessionRow(')
          ..write('documentId: $documentId, ')
          ..write('location: $location, ')
          ..write('baseIdentity: $baseIdentity, ')
          ..write('displayName: $displayName, ')
          ..write('startedAt: $startedAt, ')
          ..write('format: $format')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    documentId,
    location,
    baseIdentity,
    displayName,
    startedAt,
    format,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is JournalSessionRow &&
          other.documentId == this.documentId &&
          other.location == this.location &&
          other.baseIdentity == this.baseIdentity &&
          other.displayName == this.displayName &&
          other.startedAt == this.startedAt &&
          other.format == this.format);
}

class JournalSessionsCompanion extends UpdateCompanion<JournalSessionRow> {
  final Value<int> documentId;
  final Value<String> location;
  final Value<String> baseIdentity;
  final Value<String> displayName;
  final Value<DateTime> startedAt;
  final Value<int> format;
  const JournalSessionsCompanion({
    this.documentId = const Value.absent(),
    this.location = const Value.absent(),
    this.baseIdentity = const Value.absent(),
    this.displayName = const Value.absent(),
    this.startedAt = const Value.absent(),
    this.format = const Value.absent(),
  });
  JournalSessionsCompanion.insert({
    this.documentId = const Value.absent(),
    required String location,
    required String baseIdentity,
    required String displayName,
    required DateTime startedAt,
    this.format = const Value.absent(),
  }) : location = Value(location),
       baseIdentity = Value(baseIdentity),
       displayName = Value(displayName),
       startedAt = Value(startedAt);
  static Insertable<JournalSessionRow> custom({
    Expression<int>? documentId,
    Expression<String>? location,
    Expression<String>? baseIdentity,
    Expression<String>? displayName,
    Expression<DateTime>? startedAt,
    Expression<int>? format,
  }) {
    return RawValuesInsertable({
      if (documentId != null) 'document_id': documentId,
      if (location != null) 'location': location,
      if (baseIdentity != null) 'base_identity': baseIdentity,
      if (displayName != null) 'display_name': displayName,
      if (startedAt != null) 'started_at': startedAt,
      if (format != null) 'format': format,
    });
  }

  JournalSessionsCompanion copyWith({
    Value<int>? documentId,
    Value<String>? location,
    Value<String>? baseIdentity,
    Value<String>? displayName,
    Value<DateTime>? startedAt,
    Value<int>? format,
  }) {
    return JournalSessionsCompanion(
      documentId: documentId ?? this.documentId,
      location: location ?? this.location,
      baseIdentity: baseIdentity ?? this.baseIdentity,
      displayName: displayName ?? this.displayName,
      startedAt: startedAt ?? this.startedAt,
      format: format ?? this.format,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (documentId.present) {
      map['document_id'] = Variable<int>(documentId.value);
    }
    if (location.present) {
      map['location'] = Variable<String>(location.value);
    }
    if (baseIdentity.present) {
      map['base_identity'] = Variable<String>(baseIdentity.value);
    }
    if (displayName.present) {
      map['display_name'] = Variable<String>(displayName.value);
    }
    if (startedAt.present) {
      map['started_at'] = Variable<DateTime>(startedAt.value);
    }
    if (format.present) {
      map['format'] = Variable<int>(format.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('JournalSessionsCompanion(')
          ..write('documentId: $documentId, ')
          ..write('location: $location, ')
          ..write('baseIdentity: $baseIdentity, ')
          ..write('displayName: $displayName, ')
          ..write('startedAt: $startedAt, ')
          ..write('format: $format')
          ..write(')'))
        .toString();
  }
}

class $JournalEntriesTable extends JournalEntries
    with TableInfo<$JournalEntriesTable, JournalEntry> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $JournalEntriesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _sessionIdMeta = const VerificationMeta(
    'sessionId',
  );
  @override
  late final GeneratedColumn<int> sessionId = GeneratedColumn<int>(
    'session_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES journal_sessions (document_id) ON DELETE CASCADE',
    ),
  );
  static const VerificationMeta _sequenceMeta = const VerificationMeta(
    'sequence',
  );
  @override
  late final GeneratedColumn<int> sequence = GeneratedColumn<int>(
    'sequence',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _commandMeta = const VerificationMeta(
    'command',
  );
  @override
  late final GeneratedColumn<String> command = GeneratedColumn<String>(
    'command',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [sessionId, sequence, command];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'journal_entries';
  @override
  VerificationContext validateIntegrity(
    Insertable<JournalEntry> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('session_id')) {
      context.handle(
        _sessionIdMeta,
        sessionId.isAcceptableOrUnknown(data['session_id']!, _sessionIdMeta),
      );
    } else if (isInserting) {
      context.missing(_sessionIdMeta);
    }
    if (data.containsKey('sequence')) {
      context.handle(
        _sequenceMeta,
        sequence.isAcceptableOrUnknown(data['sequence']!, _sequenceMeta),
      );
    } else if (isInserting) {
      context.missing(_sequenceMeta);
    }
    if (data.containsKey('command')) {
      context.handle(
        _commandMeta,
        command.isAcceptableOrUnknown(data['command']!, _commandMeta),
      );
    } else if (isInserting) {
      context.missing(_commandMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {sessionId, sequence};
  @override
  JournalEntry map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return JournalEntry(
      sessionId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}session_id'],
      )!,
      sequence: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}sequence'],
      )!,
      command: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}command'],
      )!,
    );
  }

  @override
  $JournalEntriesTable createAlias(String alias) {
    return $JournalEntriesTable(attachedDatabase, alias);
  }
}

class JournalEntry extends DataClass implements Insertable<JournalEntry> {
  final int sessionId;
  final int sequence;
  final String command;
  const JournalEntry({
    required this.sessionId,
    required this.sequence,
    required this.command,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['session_id'] = Variable<int>(sessionId);
    map['sequence'] = Variable<int>(sequence);
    map['command'] = Variable<String>(command);
    return map;
  }

  JournalEntriesCompanion toCompanion(bool nullToAbsent) {
    return JournalEntriesCompanion(
      sessionId: Value(sessionId),
      sequence: Value(sequence),
      command: Value(command),
    );
  }

  factory JournalEntry.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return JournalEntry(
      sessionId: serializer.fromJson<int>(json['sessionId']),
      sequence: serializer.fromJson<int>(json['sequence']),
      command: serializer.fromJson<String>(json['command']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'sessionId': serializer.toJson<int>(sessionId),
      'sequence': serializer.toJson<int>(sequence),
      'command': serializer.toJson<String>(command),
    };
  }

  JournalEntry copyWith({int? sessionId, int? sequence, String? command}) =>
      JournalEntry(
        sessionId: sessionId ?? this.sessionId,
        sequence: sequence ?? this.sequence,
        command: command ?? this.command,
      );
  JournalEntry copyWithCompanion(JournalEntriesCompanion data) {
    return JournalEntry(
      sessionId: data.sessionId.present ? data.sessionId.value : this.sessionId,
      sequence: data.sequence.present ? data.sequence.value : this.sequence,
      command: data.command.present ? data.command.value : this.command,
    );
  }

  @override
  String toString() {
    return (StringBuffer('JournalEntry(')
          ..write('sessionId: $sessionId, ')
          ..write('sequence: $sequence, ')
          ..write('command: $command')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(sessionId, sequence, command);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is JournalEntry &&
          other.sessionId == this.sessionId &&
          other.sequence == this.sequence &&
          other.command == this.command);
}

class JournalEntriesCompanion extends UpdateCompanion<JournalEntry> {
  final Value<int> sessionId;
  final Value<int> sequence;
  final Value<String> command;
  final Value<int> rowid;
  const JournalEntriesCompanion({
    this.sessionId = const Value.absent(),
    this.sequence = const Value.absent(),
    this.command = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  JournalEntriesCompanion.insert({
    required int sessionId,
    required int sequence,
    required String command,
    this.rowid = const Value.absent(),
  }) : sessionId = Value(sessionId),
       sequence = Value(sequence),
       command = Value(command);
  static Insertable<JournalEntry> custom({
    Expression<int>? sessionId,
    Expression<int>? sequence,
    Expression<String>? command,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (sessionId != null) 'session_id': sessionId,
      if (sequence != null) 'sequence': sequence,
      if (command != null) 'command': command,
      if (rowid != null) 'rowid': rowid,
    });
  }

  JournalEntriesCompanion copyWith({
    Value<int>? sessionId,
    Value<int>? sequence,
    Value<String>? command,
    Value<int>? rowid,
  }) {
    return JournalEntriesCompanion(
      sessionId: sessionId ?? this.sessionId,
      sequence: sequence ?? this.sequence,
      command: command ?? this.command,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (sessionId.present) {
      map['session_id'] = Variable<int>(sessionId.value);
    }
    if (sequence.present) {
      map['sequence'] = Variable<int>(sequence.value);
    }
    if (command.present) {
      map['command'] = Variable<String>(command.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('JournalEntriesCompanion(')
          ..write('sessionId: $sessionId, ')
          ..write('sequence: $sequence, ')
          ..write('command: $command, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $PresetsTable extends Presets with TableInfo<$PresetsTable, PresetRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PresetsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _toolMeta = const VerificationMeta('tool');
  @override
  late final GeneratedColumn<String> tool = GeneratedColumn<String>(
    'tool',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _slotMeta = const VerificationMeta('slot');
  @override
  late final GeneratedColumn<int> slot = GeneratedColumn<int>(
    'slot',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _styleMeta = const VerificationMeta('style');
  @override
  late final GeneratedColumn<String> style = GeneratedColumn<String>(
    'style',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [tool, slot, style];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'presets';
  @override
  VerificationContext validateIntegrity(
    Insertable<PresetRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('tool')) {
      context.handle(
        _toolMeta,
        tool.isAcceptableOrUnknown(data['tool']!, _toolMeta),
      );
    } else if (isInserting) {
      context.missing(_toolMeta);
    }
    if (data.containsKey('slot')) {
      context.handle(
        _slotMeta,
        slot.isAcceptableOrUnknown(data['slot']!, _slotMeta),
      );
    } else if (isInserting) {
      context.missing(_slotMeta);
    }
    if (data.containsKey('style')) {
      context.handle(
        _styleMeta,
        style.isAcceptableOrUnknown(data['style']!, _styleMeta),
      );
    } else if (isInserting) {
      context.missing(_styleMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {tool, slot};
  @override
  PresetRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PresetRow(
      tool: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tool'],
      )!,
      slot: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}slot'],
      )!,
      style: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}style'],
      )!,
    );
  }

  @override
  $PresetsTable createAlias(String alias) {
    return $PresetsTable(attachedDatabase, alias);
  }
}

class PresetRow extends DataClass implements Insertable<PresetRow> {
  /// An `AnnotationTool` name.
  final String tool;
  final int slot;
  final String style;
  const PresetRow({
    required this.tool,
    required this.slot,
    required this.style,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['tool'] = Variable<String>(tool);
    map['slot'] = Variable<int>(slot);
    map['style'] = Variable<String>(style);
    return map;
  }

  PresetsCompanion toCompanion(bool nullToAbsent) {
    return PresetsCompanion(
      tool: Value(tool),
      slot: Value(slot),
      style: Value(style),
    );
  }

  factory PresetRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PresetRow(
      tool: serializer.fromJson<String>(json['tool']),
      slot: serializer.fromJson<int>(json['slot']),
      style: serializer.fromJson<String>(json['style']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'tool': serializer.toJson<String>(tool),
      'slot': serializer.toJson<int>(slot),
      'style': serializer.toJson<String>(style),
    };
  }

  PresetRow copyWith({String? tool, int? slot, String? style}) => PresetRow(
    tool: tool ?? this.tool,
    slot: slot ?? this.slot,
    style: style ?? this.style,
  );
  PresetRow copyWithCompanion(PresetsCompanion data) {
    return PresetRow(
      tool: data.tool.present ? data.tool.value : this.tool,
      slot: data.slot.present ? data.slot.value : this.slot,
      style: data.style.present ? data.style.value : this.style,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PresetRow(')
          ..write('tool: $tool, ')
          ..write('slot: $slot, ')
          ..write('style: $style')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(tool, slot, style);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PresetRow &&
          other.tool == this.tool &&
          other.slot == this.slot &&
          other.style == this.style);
}

class PresetsCompanion extends UpdateCompanion<PresetRow> {
  final Value<String> tool;
  final Value<int> slot;
  final Value<String> style;
  final Value<int> rowid;
  const PresetsCompanion({
    this.tool = const Value.absent(),
    this.slot = const Value.absent(),
    this.style = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PresetsCompanion.insert({
    required String tool,
    required int slot,
    required String style,
    this.rowid = const Value.absent(),
  }) : tool = Value(tool),
       slot = Value(slot),
       style = Value(style);
  static Insertable<PresetRow> custom({
    Expression<String>? tool,
    Expression<int>? slot,
    Expression<String>? style,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (tool != null) 'tool': tool,
      if (slot != null) 'slot': slot,
      if (style != null) 'style': style,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PresetsCompanion copyWith({
    Value<String>? tool,
    Value<int>? slot,
    Value<String>? style,
    Value<int>? rowid,
  }) {
    return PresetsCompanion(
      tool: tool ?? this.tool,
      slot: slot ?? this.slot,
      style: style ?? this.style,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (tool.present) {
      map['tool'] = Variable<String>(tool.value);
    }
    if (slot.present) {
      map['slot'] = Variable<int>(slot.value);
    }
    if (style.present) {
      map['style'] = Variable<String>(style.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PresetsCompanion(')
          ..write('tool: $tool, ')
          ..write('slot: $slot, ')
          ..write('style: $style, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $BookmarksTable extends Bookmarks
    with TableInfo<$BookmarksTable, BookmarkRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $BookmarksTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _documentIdMeta = const VerificationMeta(
    'documentId',
  );
  @override
  late final GeneratedColumn<int> documentId = GeneratedColumn<int>(
    'document_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES documents (id) ON DELETE CASCADE',
    ),
  );
  static const VerificationMeta _pageIndexMeta = const VerificationMeta(
    'pageIndex',
  );
  @override
  late final GeneratedColumn<int> pageIndex = GeneratedColumn<int>(
    'page_index',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    documentId,
    pageIndex,
    name,
    createdAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'bookmarks';
  @override
  VerificationContext validateIntegrity(
    Insertable<BookmarkRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('document_id')) {
      context.handle(
        _documentIdMeta,
        documentId.isAcceptableOrUnknown(data['document_id']!, _documentIdMeta),
      );
    } else if (isInserting) {
      context.missing(_documentIdMeta);
    }
    if (data.containsKey('page_index')) {
      context.handle(
        _pageIndexMeta,
        pageIndex.isAcceptableOrUnknown(data['page_index']!, _pageIndexMeta),
      );
    } else if (isInserting) {
      context.missing(_pageIndexMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {documentId, pageIndex};
  @override
  BookmarkRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return BookmarkRow(
      documentId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}document_id'],
      )!,
      pageIndex: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}page_index'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
    );
  }

  @override
  $BookmarksTable createAlias(String alias) {
    return $BookmarksTable(attachedDatabase, alias);
  }
}

class BookmarkRow extends DataClass implements Insertable<BookmarkRow> {
  final int documentId;
  final int pageIndex;
  final String? name;
  final DateTime createdAt;
  const BookmarkRow({
    required this.documentId,
    required this.pageIndex,
    this.name,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['document_id'] = Variable<int>(documentId);
    map['page_index'] = Variable<int>(pageIndex);
    if (!nullToAbsent || name != null) {
      map['name'] = Variable<String>(name);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  BookmarksCompanion toCompanion(bool nullToAbsent) {
    return BookmarksCompanion(
      documentId: Value(documentId),
      pageIndex: Value(pageIndex),
      name: name == null && nullToAbsent ? const Value.absent() : Value(name),
      createdAt: Value(createdAt),
    );
  }

  factory BookmarkRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return BookmarkRow(
      documentId: serializer.fromJson<int>(json['documentId']),
      pageIndex: serializer.fromJson<int>(json['pageIndex']),
      name: serializer.fromJson<String?>(json['name']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'documentId': serializer.toJson<int>(documentId),
      'pageIndex': serializer.toJson<int>(pageIndex),
      'name': serializer.toJson<String?>(name),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  BookmarkRow copyWith({
    int? documentId,
    int? pageIndex,
    Value<String?> name = const Value.absent(),
    DateTime? createdAt,
  }) => BookmarkRow(
    documentId: documentId ?? this.documentId,
    pageIndex: pageIndex ?? this.pageIndex,
    name: name.present ? name.value : this.name,
    createdAt: createdAt ?? this.createdAt,
  );
  BookmarkRow copyWithCompanion(BookmarksCompanion data) {
    return BookmarkRow(
      documentId: data.documentId.present
          ? data.documentId.value
          : this.documentId,
      pageIndex: data.pageIndex.present ? data.pageIndex.value : this.pageIndex,
      name: data.name.present ? data.name.value : this.name,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('BookmarkRow(')
          ..write('documentId: $documentId, ')
          ..write('pageIndex: $pageIndex, ')
          ..write('name: $name, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(documentId, pageIndex, name, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is BookmarkRow &&
          other.documentId == this.documentId &&
          other.pageIndex == this.pageIndex &&
          other.name == this.name &&
          other.createdAt == this.createdAt);
}

class BookmarksCompanion extends UpdateCompanion<BookmarkRow> {
  final Value<int> documentId;
  final Value<int> pageIndex;
  final Value<String?> name;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const BookmarksCompanion({
    this.documentId = const Value.absent(),
    this.pageIndex = const Value.absent(),
    this.name = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  BookmarksCompanion.insert({
    required int documentId,
    required int pageIndex,
    this.name = const Value.absent(),
    required DateTime createdAt,
    this.rowid = const Value.absent(),
  }) : documentId = Value(documentId),
       pageIndex = Value(pageIndex),
       createdAt = Value(createdAt);
  static Insertable<BookmarkRow> custom({
    Expression<int>? documentId,
    Expression<int>? pageIndex,
    Expression<String>? name,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (documentId != null) 'document_id': documentId,
      if (pageIndex != null) 'page_index': pageIndex,
      if (name != null) 'name': name,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  BookmarksCompanion copyWith({
    Value<int>? documentId,
    Value<int>? pageIndex,
    Value<String?>? name,
    Value<DateTime>? createdAt,
    Value<int>? rowid,
  }) {
    return BookmarksCompanion(
      documentId: documentId ?? this.documentId,
      pageIndex: pageIndex ?? this.pageIndex,
      name: name ?? this.name,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (documentId.present) {
      map['document_id'] = Variable<int>(documentId.value);
    }
    if (pageIndex.present) {
      map['page_index'] = Variable<int>(pageIndex.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('BookmarksCompanion(')
          ..write('documentId: $documentId, ')
          ..write('pageIndex: $pageIndex, ')
          ..write('name: $name, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ColourLabelsTable extends ColourLabels
    with TableInfo<$ColourLabelsTable, ColourLabelRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ColourLabelsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _colourMeta = const VerificationMeta('colour');
  @override
  late final GeneratedColumn<int> colour = GeneratedColumn<int>(
    'colour',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _labelMeta = const VerificationMeta('label');
  @override
  late final GeneratedColumn<String> label = GeneratedColumn<String>(
    'label',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [colour, label];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'colour_labels';
  @override
  VerificationContext validateIntegrity(
    Insertable<ColourLabelRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('colour')) {
      context.handle(
        _colourMeta,
        colour.isAcceptableOrUnknown(data['colour']!, _colourMeta),
      );
    }
    if (data.containsKey('label')) {
      context.handle(
        _labelMeta,
        label.isAcceptableOrUnknown(data['label']!, _labelMeta),
      );
    } else if (isInserting) {
      context.missing(_labelMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {colour};
  @override
  ColourLabelRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ColourLabelRow(
      colour: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}colour'],
      )!,
      label: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}label'],
      )!,
    );
  }

  @override
  $ColourLabelsTable createAlias(String alias) {
    return $ColourLabelsTable(attachedDatabase, alias);
  }
}

class ColourLabelRow extends DataClass implements Insertable<ColourLabelRow> {
  /// 0xRRGGBB, no alpha.
  final int colour;
  final String label;
  const ColourLabelRow({required this.colour, required this.label});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['colour'] = Variable<int>(colour);
    map['label'] = Variable<String>(label);
    return map;
  }

  ColourLabelsCompanion toCompanion(bool nullToAbsent) {
    return ColourLabelsCompanion(colour: Value(colour), label: Value(label));
  }

  factory ColourLabelRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ColourLabelRow(
      colour: serializer.fromJson<int>(json['colour']),
      label: serializer.fromJson<String>(json['label']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'colour': serializer.toJson<int>(colour),
      'label': serializer.toJson<String>(label),
    };
  }

  ColourLabelRow copyWith({int? colour, String? label}) =>
      ColourLabelRow(colour: colour ?? this.colour, label: label ?? this.label);
  ColourLabelRow copyWithCompanion(ColourLabelsCompanion data) {
    return ColourLabelRow(
      colour: data.colour.present ? data.colour.value : this.colour,
      label: data.label.present ? data.label.value : this.label,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ColourLabelRow(')
          ..write('colour: $colour, ')
          ..write('label: $label')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(colour, label);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ColourLabelRow &&
          other.colour == this.colour &&
          other.label == this.label);
}

class ColourLabelsCompanion extends UpdateCompanion<ColourLabelRow> {
  final Value<int> colour;
  final Value<String> label;
  const ColourLabelsCompanion({
    this.colour = const Value.absent(),
    this.label = const Value.absent(),
  });
  ColourLabelsCompanion.insert({
    this.colour = const Value.absent(),
    required String label,
  }) : label = Value(label);
  static Insertable<ColourLabelRow> custom({
    Expression<int>? colour,
    Expression<String>? label,
  }) {
    return RawValuesInsertable({
      if (colour != null) 'colour': colour,
      if (label != null) 'label': label,
    });
  }

  ColourLabelsCompanion copyWith({Value<int>? colour, Value<String>? label}) {
    return ColourLabelsCompanion(
      colour: colour ?? this.colour,
      label: label ?? this.label,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (colour.present) {
      map['colour'] = Variable<int>(colour.value);
    }
    if (label.present) {
      map['label'] = Variable<String>(label.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ColourLabelsCompanion(')
          ..write('colour: $colour, ')
          ..write('label: $label')
          ..write(')'))
        .toString();
  }
}

class $CustomStampsTable extends CustomStamps
    with TableInfo<$CustomStampsTable, CustomStampRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CustomStampsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _stampTextMeta = const VerificationMeta(
    'stampText',
  );
  @override
  late final GeneratedColumn<String> stampText = GeneratedColumn<String>(
    'stamp_text',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _addedAtMeta = const VerificationMeta(
    'addedAt',
  );
  @override
  late final GeneratedColumn<int> addedAt = GeneratedColumn<int>(
    'added_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [stampText, addedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'custom_stamps';
  @override
  VerificationContext validateIntegrity(
    Insertable<CustomStampRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('stamp_text')) {
      context.handle(
        _stampTextMeta,
        stampText.isAcceptableOrUnknown(data['stamp_text']!, _stampTextMeta),
      );
    } else if (isInserting) {
      context.missing(_stampTextMeta);
    }
    if (data.containsKey('added_at')) {
      context.handle(
        _addedAtMeta,
        addedAt.isAcceptableOrUnknown(data['added_at']!, _addedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_addedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {stampText};
  @override
  CustomStampRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CustomStampRow(
      stampText: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}stamp_text'],
      )!,
      addedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}added_at'],
      )!,
    );
  }

  @override
  $CustomStampsTable createAlias(String alias) {
    return $CustomStampsTable(attachedDatabase, alias);
  }
}

class CustomStampRow extends DataClass implements Insertable<CustomStampRow> {
  /// The stamp's text, trimmed.
  final String stampText;

  /// When it was added, Unix seconds: the order the style panel shows.
  final int addedAt;
  const CustomStampRow({required this.stampText, required this.addedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['stamp_text'] = Variable<String>(stampText);
    map['added_at'] = Variable<int>(addedAt);
    return map;
  }

  CustomStampsCompanion toCompanion(bool nullToAbsent) {
    return CustomStampsCompanion(
      stampText: Value(stampText),
      addedAt: Value(addedAt),
    );
  }

  factory CustomStampRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return CustomStampRow(
      stampText: serializer.fromJson<String>(json['stampText']),
      addedAt: serializer.fromJson<int>(json['addedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'stampText': serializer.toJson<String>(stampText),
      'addedAt': serializer.toJson<int>(addedAt),
    };
  }

  CustomStampRow copyWith({String? stampText, int? addedAt}) => CustomStampRow(
    stampText: stampText ?? this.stampText,
    addedAt: addedAt ?? this.addedAt,
  );
  CustomStampRow copyWithCompanion(CustomStampsCompanion data) {
    return CustomStampRow(
      stampText: data.stampText.present ? data.stampText.value : this.stampText,
      addedAt: data.addedAt.present ? data.addedAt.value : this.addedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('CustomStampRow(')
          ..write('stampText: $stampText, ')
          ..write('addedAt: $addedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(stampText, addedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CustomStampRow &&
          other.stampText == this.stampText &&
          other.addedAt == this.addedAt);
}

class CustomStampsCompanion extends UpdateCompanion<CustomStampRow> {
  final Value<String> stampText;
  final Value<int> addedAt;
  final Value<int> rowid;
  const CustomStampsCompanion({
    this.stampText = const Value.absent(),
    this.addedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CustomStampsCompanion.insert({
    required String stampText,
    required int addedAt,
    this.rowid = const Value.absent(),
  }) : stampText = Value(stampText),
       addedAt = Value(addedAt);
  static Insertable<CustomStampRow> custom({
    Expression<String>? stampText,
    Expression<int>? addedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (stampText != null) 'stamp_text': stampText,
      if (addedAt != null) 'added_at': addedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CustomStampsCompanion copyWith({
    Value<String>? stampText,
    Value<int>? addedAt,
    Value<int>? rowid,
  }) {
    return CustomStampsCompanion(
      stampText: stampText ?? this.stampText,
      addedAt: addedAt ?? this.addedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (stampText.present) {
      map['stamp_text'] = Variable<String>(stampText.value);
    }
    if (addedAt.present) {
      map['added_at'] = Variable<int>(addedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CustomStampsCompanion(')
          ..write('stampText: $stampText, ')
          ..write('addedAt: $addedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$LibraryDatabase extends GeneratedDatabase {
  _$LibraryDatabase(QueryExecutor e) : super(e);
  $LibraryDatabaseManager get managers => $LibraryDatabaseManager(this);
  late final $DocumentsTable documents = $DocumentsTable(this);
  late final $FoldersTable folders = $FoldersTable(this);
  late final $OpenTabsTable openTabs = $OpenTabsTable(this);
  late final $JournalSessionsTable journalSessions = $JournalSessionsTable(
    this,
  );
  late final $JournalEntriesTable journalEntries = $JournalEntriesTable(this);
  late final $PresetsTable presets = $PresetsTable(this);
  late final $BookmarksTable bookmarks = $BookmarksTable(this);
  late final $ColourLabelsTable colourLabels = $ColourLabelsTable(this);
  late final $CustomStampsTable customStamps = $CustomStampsTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    documents,
    folders,
    openTabs,
    journalSessions,
    journalEntries,
    presets,
    bookmarks,
    colourLabels,
    customStamps,
  ];
  @override
  StreamQueryUpdateRules get streamUpdateRules => const StreamQueryUpdateRules([
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'journal_sessions',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('journal_entries', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'documents',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('bookmarks', kind: UpdateKind.delete)],
    ),
  ]);
}

typedef $$DocumentsTableCreateCompanionBuilder = DocumentsCompanion Function({
  Value<int> id,
  required String identity,
  Value<String?> uri,
  required String displayName,
  Value<int> pageCount,
  Value<int> page,
  Value<double> pageX,
  Value<double> pageY,
  Value<double> zoom,
  Value<bool> rightToLeft,
  Value<bool> favorite,
  Value<bool?> autosave,
  Value<bool> inRecents,
  required DateTime lastOpenedAt,
});
typedef $$DocumentsTableUpdateCompanionBuilder = DocumentsCompanion Function({
  Value<int> id,
  Value<String> identity,
  Value<String?> uri,
  Value<String> displayName,
  Value<int> pageCount,
  Value<int> page,
  Value<double> pageX,
  Value<double> pageY,
  Value<double> zoom,
  Value<bool> rightToLeft,
  Value<bool> favorite,
  Value<bool?> autosave,
  Value<bool> inRecents,
  Value<DateTime> lastOpenedAt,
});

final class $$DocumentsTableReferences
    extends BaseReferences<_$LibraryDatabase, $DocumentsTable, DocumentRow> {
  $$DocumentsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$BookmarksTable, List<BookmarkRow>>
  _bookmarksRefsTable(_$LibraryDatabase db) => MultiTypedResultKey.fromTable(
    db.bookmarks,
    aliasName: 'documents__id__bookmarks__document_id',
  );

  $$BookmarksTableProcessedTableManager get bookmarksRefs {
    final manager = $$BookmarksTableTableManager(
      $_db,
      $_db.bookmarks,
    ).filter((f) => f.documentId.id.sqlEquals($_itemColumn<int>('id')!));

    final cache = $_typedResult.readTableOrNull(_bookmarksRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$DocumentsTableFilterComposer
    extends Composer<_$LibraryDatabase, $DocumentsTable> {
  $$DocumentsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get identity => $composableBuilder(
    column: $table.identity,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get uri => $composableBuilder(
    column: $table.uri,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get displayName => $composableBuilder(
    column: $table.displayName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get pageCount => $composableBuilder(
    column: $table.pageCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get page => $composableBuilder(
    column: $table.page,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get pageX => $composableBuilder(
    column: $table.pageX,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get pageY => $composableBuilder(
    column: $table.pageY,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get zoom => $composableBuilder(
    column: $table.zoom,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get rightToLeft => $composableBuilder(
    column: $table.rightToLeft,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get favorite => $composableBuilder(
    column: $table.favorite,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get autosave => $composableBuilder(
    column: $table.autosave,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get inRecents => $composableBuilder(
    column: $table.inRecents,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get lastOpenedAt => $composableBuilder(
    column: $table.lastOpenedAt,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> bookmarksRefs(
    Expression<bool> Function($$BookmarksTableFilterComposer f) f,
  ) {
    final $$BookmarksTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.bookmarks,
      getReferencedColumn: (t) => t.documentId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$BookmarksTableFilterComposer(
            $db: $db,
            $table: $db.bookmarks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$DocumentsTableOrderingComposer
    extends Composer<_$LibraryDatabase, $DocumentsTable> {
  $$DocumentsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get identity => $composableBuilder(
    column: $table.identity,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get uri => $composableBuilder(
    column: $table.uri,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get displayName => $composableBuilder(
    column: $table.displayName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get pageCount => $composableBuilder(
    column: $table.pageCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get page => $composableBuilder(
    column: $table.page,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get pageX => $composableBuilder(
    column: $table.pageX,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get pageY => $composableBuilder(
    column: $table.pageY,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get zoom => $composableBuilder(
    column: $table.zoom,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get rightToLeft => $composableBuilder(
    column: $table.rightToLeft,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get favorite => $composableBuilder(
    column: $table.favorite,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get autosave => $composableBuilder(
    column: $table.autosave,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get inRecents => $composableBuilder(
    column: $table.inRecents,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get lastOpenedAt => $composableBuilder(
    column: $table.lastOpenedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$DocumentsTableAnnotationComposer
    extends Composer<_$LibraryDatabase, $DocumentsTable> {
  $$DocumentsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get identity =>
      $composableBuilder(column: $table.identity, builder: (column) => column);

  GeneratedColumn<String> get uri =>
      $composableBuilder(column: $table.uri, builder: (column) => column);

  GeneratedColumn<String> get displayName => $composableBuilder(
    column: $table.displayName,
    builder: (column) => column,
  );

  GeneratedColumn<int> get pageCount =>
      $composableBuilder(column: $table.pageCount, builder: (column) => column);

  GeneratedColumn<int> get page =>
      $composableBuilder(column: $table.page, builder: (column) => column);

  GeneratedColumn<double> get pageX =>
      $composableBuilder(column: $table.pageX, builder: (column) => column);

  GeneratedColumn<double> get pageY =>
      $composableBuilder(column: $table.pageY, builder: (column) => column);

  GeneratedColumn<double> get zoom =>
      $composableBuilder(column: $table.zoom, builder: (column) => column);

  GeneratedColumn<bool> get rightToLeft => $composableBuilder(
    column: $table.rightToLeft,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get favorite =>
      $composableBuilder(column: $table.favorite, builder: (column) => column);

  GeneratedColumn<bool> get autosave =>
      $composableBuilder(column: $table.autosave, builder: (column) => column);

  GeneratedColumn<bool> get inRecents =>
      $composableBuilder(column: $table.inRecents, builder: (column) => column);

  GeneratedColumn<DateTime> get lastOpenedAt => $composableBuilder(
    column: $table.lastOpenedAt,
    builder: (column) => column,
  );

  Expression<T> bookmarksRefs<T extends Object>(
    Expression<T> Function($$BookmarksTableAnnotationComposer a) f,
  ) {
    final $$BookmarksTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.bookmarks,
      getReferencedColumn: (t) => t.documentId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$BookmarksTableAnnotationComposer(
            $db: $db,
            $table: $db.bookmarks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$DocumentsTableTableManager
    extends
        RootTableManager<
          _$LibraryDatabase,
          $DocumentsTable,
          DocumentRow,
          $$DocumentsTableFilterComposer,
          $$DocumentsTableOrderingComposer,
          $$DocumentsTableAnnotationComposer,
          $$DocumentsTableCreateCompanionBuilder,
          $$DocumentsTableUpdateCompanionBuilder,
          (DocumentRow, $$DocumentsTableReferences),
          DocumentRow,
          PrefetchHooks Function({bool bookmarksRefs})
        > {
  $$DocumentsTableTableManager(_$LibraryDatabase db, $DocumentsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$DocumentsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$DocumentsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$DocumentsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> identity = const Value.absent(),
                Value<String?> uri = const Value.absent(),
                Value<String> displayName = const Value.absent(),
                Value<int> pageCount = const Value.absent(),
                Value<int> page = const Value.absent(),
                Value<double> pageX = const Value.absent(),
                Value<double> pageY = const Value.absent(),
                Value<double> zoom = const Value.absent(),
                Value<bool> rightToLeft = const Value.absent(),
                Value<bool> favorite = const Value.absent(),
                Value<bool?> autosave = const Value.absent(),
                Value<bool> inRecents = const Value.absent(),
                Value<DateTime> lastOpenedAt = const Value.absent(),
              }) => DocumentsCompanion(
                id: id,
                identity: identity,
                uri: uri,
                displayName: displayName,
                pageCount: pageCount,
                page: page,
                pageX: pageX,
                pageY: pageY,
                zoom: zoom,
                rightToLeft: rightToLeft,
                favorite: favorite,
                autosave: autosave,
                inRecents: inRecents,
                lastOpenedAt: lastOpenedAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String identity,
                Value<String?> uri = const Value.absent(),
                required String displayName,
                Value<int> pageCount = const Value.absent(),
                Value<int> page = const Value.absent(),
                Value<double> pageX = const Value.absent(),
                Value<double> pageY = const Value.absent(),
                Value<double> zoom = const Value.absent(),
                Value<bool> rightToLeft = const Value.absent(),
                Value<bool> favorite = const Value.absent(),
                Value<bool?> autosave = const Value.absent(),
                Value<bool> inRecents = const Value.absent(),
                required DateTime lastOpenedAt,
              }) => DocumentsCompanion.insert(
                id: id,
                identity: identity,
                uri: uri,
                displayName: displayName,
                pageCount: pageCount,
                page: page,
                pageX: pageX,
                pageY: pageY,
                zoom: zoom,
                rightToLeft: rightToLeft,
                favorite: favorite,
                autosave: autosave,
                inRecents: inRecents,
                lastOpenedAt: lastOpenedAt,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$DocumentsTable, DocumentRow>(table),
                  $$DocumentsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({bookmarksRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [if (bookmarksRefs) db.bookmarks],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (bookmarksRefs)
                    await $_getPrefetchedDataByColumns<
                      DocumentRow,
                      $DocumentsTable,
                      BookmarkRow,
                      $BookmarksTable
                    >(
                      currentTable: table,
                      referencedTable: $$DocumentsTableReferences
                          ._bookmarksRefsTable(db),
                      managerFromTypedResult: (p0) =>
                          $$DocumentsTableReferences(
                            db,
                            table,
                            p0,
                          ).bookmarksRefs,
                      currentColumn: 'id',
                      referencedColumn: 'document_id',
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$DocumentsTableProcessedTableManager =
    ProcessedTableManager<
      _$LibraryDatabase,
      $DocumentsTable,
      DocumentRow,
      $$DocumentsTableFilterComposer,
      $$DocumentsTableOrderingComposer,
      $$DocumentsTableAnnotationComposer,
      $$DocumentsTableCreateCompanionBuilder,
      $$DocumentsTableUpdateCompanionBuilder,
      (DocumentRow, $$DocumentsTableReferences),
      DocumentRow,
      PrefetchHooks Function({bool bookmarksRefs})
    >;
typedef $$FoldersTableCreateCompanionBuilder = FoldersCompanion Function({
  Value<int> id,
  required String treeUri,
  required String displayName,
  required DateTime addedAt,
});
typedef $$FoldersTableUpdateCompanionBuilder = FoldersCompanion Function({
  Value<int> id,
  Value<String> treeUri,
  Value<String> displayName,
  Value<DateTime> addedAt,
});

class $$FoldersTableFilterComposer
    extends Composer<_$LibraryDatabase, $FoldersTable> {
  $$FoldersTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get treeUri => $composableBuilder(
    column: $table.treeUri,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get displayName => $composableBuilder(
    column: $table.displayName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get addedAt => $composableBuilder(
    column: $table.addedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$FoldersTableOrderingComposer
    extends Composer<_$LibraryDatabase, $FoldersTable> {
  $$FoldersTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get treeUri => $composableBuilder(
    column: $table.treeUri,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get displayName => $composableBuilder(
    column: $table.displayName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get addedAt => $composableBuilder(
    column: $table.addedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$FoldersTableAnnotationComposer
    extends Composer<_$LibraryDatabase, $FoldersTable> {
  $$FoldersTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get treeUri =>
      $composableBuilder(column: $table.treeUri, builder: (column) => column);

  GeneratedColumn<String> get displayName => $composableBuilder(
    column: $table.displayName,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get addedAt =>
      $composableBuilder(column: $table.addedAt, builder: (column) => column);
}

class $$FoldersTableTableManager
    extends
        RootTableManager<
          _$LibraryDatabase,
          $FoldersTable,
          LibraryFolderRow,
          $$FoldersTableFilterComposer,
          $$FoldersTableOrderingComposer,
          $$FoldersTableAnnotationComposer,
          $$FoldersTableCreateCompanionBuilder,
          $$FoldersTableUpdateCompanionBuilder,
          (
            LibraryFolderRow,
            BaseReferences<_$LibraryDatabase, $FoldersTable, LibraryFolderRow>,
          ),
          LibraryFolderRow,
          PrefetchHooks Function()
        > {
  $$FoldersTableTableManager(_$LibraryDatabase db, $FoldersTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$FoldersTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$FoldersTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$FoldersTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> treeUri = const Value.absent(),
                Value<String> displayName = const Value.absent(),
                Value<DateTime> addedAt = const Value.absent(),
              }) => FoldersCompanion(
                id: id,
                treeUri: treeUri,
                displayName: displayName,
                addedAt: addedAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String treeUri,
                required String displayName,
                required DateTime addedAt,
              }) => FoldersCompanion.insert(
                id: id,
                treeUri: treeUri,
                displayName: displayName,
                addedAt: addedAt,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$FoldersTable, LibraryFolderRow>(table),
                  BaseReferences<
                    _$LibraryDatabase,
                    $FoldersTable,
                    LibraryFolderRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$FoldersTableProcessedTableManager =
    ProcessedTableManager<
      _$LibraryDatabase,
      $FoldersTable,
      LibraryFolderRow,
      $$FoldersTableFilterComposer,
      $$FoldersTableOrderingComposer,
      $$FoldersTableAnnotationComposer,
      $$FoldersTableCreateCompanionBuilder,
      $$FoldersTableUpdateCompanionBuilder,
      (
        LibraryFolderRow,
        BaseReferences<_$LibraryDatabase, $FoldersTable, LibraryFolderRow>,
      ),
      LibraryFolderRow,
      PrefetchHooks Function()
    >;
typedef $$OpenTabsTableCreateCompanionBuilder = OpenTabsCompanion Function({
  Value<int> documentId,
  required int position,
  Value<bool> active,
});
typedef $$OpenTabsTableUpdateCompanionBuilder = OpenTabsCompanion Function({
  Value<int> documentId,
  Value<int> position,
  Value<bool> active,
});

class $$OpenTabsTableFilterComposer
    extends Composer<_$LibraryDatabase, $OpenTabsTable> {
  $$OpenTabsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get documentId => $composableBuilder(
    column: $table.documentId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get active => $composableBuilder(
    column: $table.active,
    builder: (column) => ColumnFilters(column),
  );
}

class $$OpenTabsTableOrderingComposer
    extends Composer<_$LibraryDatabase, $OpenTabsTable> {
  $$OpenTabsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get documentId => $composableBuilder(
    column: $table.documentId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get active => $composableBuilder(
    column: $table.active,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$OpenTabsTableAnnotationComposer
    extends Composer<_$LibraryDatabase, $OpenTabsTable> {
  $$OpenTabsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get documentId => $composableBuilder(
    column: $table.documentId,
    builder: (column) => column,
  );

  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  GeneratedColumn<bool> get active =>
      $composableBuilder(column: $table.active, builder: (column) => column);
}

class $$OpenTabsTableTableManager
    extends
        RootTableManager<
          _$LibraryDatabase,
          $OpenTabsTable,
          OpenTabRow,
          $$OpenTabsTableFilterComposer,
          $$OpenTabsTableOrderingComposer,
          $$OpenTabsTableAnnotationComposer,
          $$OpenTabsTableCreateCompanionBuilder,
          $$OpenTabsTableUpdateCompanionBuilder,
          (
            OpenTabRow,
            BaseReferences<_$LibraryDatabase, $OpenTabsTable, OpenTabRow>,
          ),
          OpenTabRow,
          PrefetchHooks Function()
        > {
  $$OpenTabsTableTableManager(_$LibraryDatabase db, $OpenTabsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$OpenTabsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$OpenTabsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$OpenTabsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> documentId = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<bool> active = const Value.absent(),
              }) => OpenTabsCompanion(
                documentId: documentId,
                position: position,
                active: active,
              ),
          createCompanionCallback:
              ({
                Value<int> documentId = const Value.absent(),
                required int position,
                Value<bool> active = const Value.absent(),
              }) => OpenTabsCompanion.insert(
                documentId: documentId,
                position: position,
                active: active,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$OpenTabsTable, OpenTabRow>(table),
                  BaseReferences<_$LibraryDatabase, $OpenTabsTable, OpenTabRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$OpenTabsTableProcessedTableManager =
    ProcessedTableManager<
      _$LibraryDatabase,
      $OpenTabsTable,
      OpenTabRow,
      $$OpenTabsTableFilterComposer,
      $$OpenTabsTableOrderingComposer,
      $$OpenTabsTableAnnotationComposer,
      $$OpenTabsTableCreateCompanionBuilder,
      $$OpenTabsTableUpdateCompanionBuilder,
      (
        OpenTabRow,
        BaseReferences<_$LibraryDatabase, $OpenTabsTable, OpenTabRow>,
      ),
      OpenTabRow,
      PrefetchHooks Function()
    >;
typedef $$JournalSessionsTableCreateCompanionBuilder =
    JournalSessionsCompanion Function({
      Value<int> documentId,
      required String location,
      required String baseIdentity,
      required String displayName,
      required DateTime startedAt,
      Value<int> format,
    });
typedef $$JournalSessionsTableUpdateCompanionBuilder =
    JournalSessionsCompanion Function({
      Value<int> documentId,
      Value<String> location,
      Value<String> baseIdentity,
      Value<String> displayName,
      Value<DateTime> startedAt,
      Value<int> format,
    });

final class $$JournalSessionsTableReferences
    extends
        BaseReferences<
          _$LibraryDatabase,
          $JournalSessionsTable,
          JournalSessionRow
        > {
  $$JournalSessionsTableReferences(
    super.$_db,
    super.$_table,
    super.$_typedResult,
  );

  static MultiTypedResultKey<$JournalEntriesTable, List<JournalEntry>>
  _journalEntriesRefsTable(_$LibraryDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.journalEntries,
        aliasName: 'journal_sessions__document_id__journal_entries__session_id',
      );

  $$JournalEntriesTableProcessedTableManager get journalEntriesRefs {
    final manager = $$JournalEntriesTableTableManager($_db, $_db.journalEntries)
        .filter(
          (f) => f.sessionId.documentId.sqlEquals(
            $_itemColumn<int>('document_id')!,
          ),
        );

    final cache = $_typedResult.readTableOrNull(_journalEntriesRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$JournalSessionsTableFilterComposer
    extends Composer<_$LibraryDatabase, $JournalSessionsTable> {
  $$JournalSessionsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get documentId => $composableBuilder(
    column: $table.documentId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get location => $composableBuilder(
    column: $table.location,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get baseIdentity => $composableBuilder(
    column: $table.baseIdentity,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get displayName => $composableBuilder(
    column: $table.displayName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get startedAt => $composableBuilder(
    column: $table.startedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get format => $composableBuilder(
    column: $table.format,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> journalEntriesRefs(
    Expression<bool> Function($$JournalEntriesTableFilterComposer f) f,
  ) {
    final $$JournalEntriesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.journalEntries,
      getReferencedColumn: (t) => t.sessionId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$JournalEntriesTableFilterComposer(
            $db: $db,
            $table: $db.journalEntries,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$JournalSessionsTableOrderingComposer
    extends Composer<_$LibraryDatabase, $JournalSessionsTable> {
  $$JournalSessionsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get documentId => $composableBuilder(
    column: $table.documentId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get location => $composableBuilder(
    column: $table.location,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get baseIdentity => $composableBuilder(
    column: $table.baseIdentity,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get displayName => $composableBuilder(
    column: $table.displayName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get startedAt => $composableBuilder(
    column: $table.startedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get format => $composableBuilder(
    column: $table.format,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$JournalSessionsTableAnnotationComposer
    extends Composer<_$LibraryDatabase, $JournalSessionsTable> {
  $$JournalSessionsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get documentId => $composableBuilder(
    column: $table.documentId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get location =>
      $composableBuilder(column: $table.location, builder: (column) => column);

  GeneratedColumn<String> get baseIdentity => $composableBuilder(
    column: $table.baseIdentity,
    builder: (column) => column,
  );

  GeneratedColumn<String> get displayName => $composableBuilder(
    column: $table.displayName,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get startedAt =>
      $composableBuilder(column: $table.startedAt, builder: (column) => column);

  GeneratedColumn<int> get format =>
      $composableBuilder(column: $table.format, builder: (column) => column);

  Expression<T> journalEntriesRefs<T extends Object>(
    Expression<T> Function($$JournalEntriesTableAnnotationComposer a) f,
  ) {
    final $$JournalEntriesTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.journalEntries,
      getReferencedColumn: (t) => t.sessionId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$JournalEntriesTableAnnotationComposer(
            $db: $db,
            $table: $db.journalEntries,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$JournalSessionsTableTableManager
    extends
        RootTableManager<
          _$LibraryDatabase,
          $JournalSessionsTable,
          JournalSessionRow,
          $$JournalSessionsTableFilterComposer,
          $$JournalSessionsTableOrderingComposer,
          $$JournalSessionsTableAnnotationComposer,
          $$JournalSessionsTableCreateCompanionBuilder,
          $$JournalSessionsTableUpdateCompanionBuilder,
          (JournalSessionRow, $$JournalSessionsTableReferences),
          JournalSessionRow,
          PrefetchHooks Function({bool journalEntriesRefs})
        > {
  $$JournalSessionsTableTableManager(
    _$LibraryDatabase db,
    $JournalSessionsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$JournalSessionsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$JournalSessionsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$JournalSessionsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> documentId = const Value.absent(),
                Value<String> location = const Value.absent(),
                Value<String> baseIdentity = const Value.absent(),
                Value<String> displayName = const Value.absent(),
                Value<DateTime> startedAt = const Value.absent(),
                Value<int> format = const Value.absent(),
              }) => JournalSessionsCompanion(
                documentId: documentId,
                location: location,
                baseIdentity: baseIdentity,
                displayName: displayName,
                startedAt: startedAt,
                format: format,
              ),
          createCompanionCallback:
              ({
                Value<int> documentId = const Value.absent(),
                required String location,
                required String baseIdentity,
                required String displayName,
                required DateTime startedAt,
                Value<int> format = const Value.absent(),
              }) => JournalSessionsCompanion.insert(
                documentId: documentId,
                location: location,
                baseIdentity: baseIdentity,
                displayName: displayName,
                startedAt: startedAt,
                format: format,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$JournalSessionsTable, JournalSessionRow>(table),
                  $$JournalSessionsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({journalEntriesRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [
                if (journalEntriesRefs) db.journalEntries,
              ],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (journalEntriesRefs)
                    await $_getPrefetchedDataByColumns<
                      JournalSessionRow,
                      $JournalSessionsTable,
                      JournalEntry,
                      $JournalEntriesTable
                    >(
                      currentTable: table,
                      referencedTable: $$JournalSessionsTableReferences
                          ._journalEntriesRefsTable(db),
                      managerFromTypedResult: (p0) =>
                          $$JournalSessionsTableReferences(
                            db,
                            table,
                            p0,
                          ).journalEntriesRefs,
                      currentColumn: 'document_id',
                      referencedColumn: 'session_id',
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$JournalSessionsTableProcessedTableManager =
    ProcessedTableManager<
      _$LibraryDatabase,
      $JournalSessionsTable,
      JournalSessionRow,
      $$JournalSessionsTableFilterComposer,
      $$JournalSessionsTableOrderingComposer,
      $$JournalSessionsTableAnnotationComposer,
      $$JournalSessionsTableCreateCompanionBuilder,
      $$JournalSessionsTableUpdateCompanionBuilder,
      (JournalSessionRow, $$JournalSessionsTableReferences),
      JournalSessionRow,
      PrefetchHooks Function({bool journalEntriesRefs})
    >;
typedef $$JournalEntriesTableCreateCompanionBuilder =
    JournalEntriesCompanion Function({
      required int sessionId,
      required int sequence,
      required String command,
      Value<int> rowid,
    });
typedef $$JournalEntriesTableUpdateCompanionBuilder =
    JournalEntriesCompanion Function({
      Value<int> sessionId,
      Value<int> sequence,
      Value<String> command,
      Value<int> rowid,
    });

final class $$JournalEntriesTableReferences
    extends
        BaseReferences<_$LibraryDatabase, $JournalEntriesTable, JournalEntry> {
  $$JournalEntriesTableReferences(
    super.$_db,
    super.$_table,
    super.$_typedResult,
  );

  static $JournalSessionsTable _sessionIdTable(_$LibraryDatabase db) =>
      db.journalSessions.createAlias(
        'journal_entries__session_id__journal_sessions__document_id',
      );

  $$JournalSessionsTableProcessedTableManager get sessionId {
    final $_column = $_itemColumn<int>('session_id')!;

    final manager = $$JournalSessionsTableTableManager(
      $_db,
      $_db.journalSessions,
    ).filter((f) => f.documentId.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_sessionIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$JournalEntriesTableFilterComposer
    extends Composer<_$LibraryDatabase, $JournalEntriesTable> {
  $$JournalEntriesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get sequence => $composableBuilder(
    column: $table.sequence,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get command => $composableBuilder(
    column: $table.command,
    builder: (column) => ColumnFilters(column),
  );

  $$JournalSessionsTableFilterComposer get sessionId {
    final $$JournalSessionsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sessionId,
      referencedTable: $db.journalSessions,
      getReferencedColumn: (t) => t.documentId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$JournalSessionsTableFilterComposer(
            $db: $db,
            $table: $db.journalSessions,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$JournalEntriesTableOrderingComposer
    extends Composer<_$LibraryDatabase, $JournalEntriesTable> {
  $$JournalEntriesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get sequence => $composableBuilder(
    column: $table.sequence,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get command => $composableBuilder(
    column: $table.command,
    builder: (column) => ColumnOrderings(column),
  );

  $$JournalSessionsTableOrderingComposer get sessionId {
    final $$JournalSessionsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sessionId,
      referencedTable: $db.journalSessions,
      getReferencedColumn: (t) => t.documentId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$JournalSessionsTableOrderingComposer(
            $db: $db,
            $table: $db.journalSessions,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$JournalEntriesTableAnnotationComposer
    extends Composer<_$LibraryDatabase, $JournalEntriesTable> {
  $$JournalEntriesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get sequence =>
      $composableBuilder(column: $table.sequence, builder: (column) => column);

  GeneratedColumn<String> get command =>
      $composableBuilder(column: $table.command, builder: (column) => column);

  $$JournalSessionsTableAnnotationComposer get sessionId {
    final $$JournalSessionsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sessionId,
      referencedTable: $db.journalSessions,
      getReferencedColumn: (t) => t.documentId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$JournalSessionsTableAnnotationComposer(
            $db: $db,
            $table: $db.journalSessions,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$JournalEntriesTableTableManager
    extends
        RootTableManager<
          _$LibraryDatabase,
          $JournalEntriesTable,
          JournalEntry,
          $$JournalEntriesTableFilterComposer,
          $$JournalEntriesTableOrderingComposer,
          $$JournalEntriesTableAnnotationComposer,
          $$JournalEntriesTableCreateCompanionBuilder,
          $$JournalEntriesTableUpdateCompanionBuilder,
          (JournalEntry, $$JournalEntriesTableReferences),
          JournalEntry,
          PrefetchHooks Function({bool sessionId})
        > {
  $$JournalEntriesTableTableManager(
    _$LibraryDatabase db,
    $JournalEntriesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$JournalEntriesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$JournalEntriesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$JournalEntriesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> sessionId = const Value.absent(),
                Value<int> sequence = const Value.absent(),
                Value<String> command = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => JournalEntriesCompanion(
                sessionId: sessionId,
                sequence: sequence,
                command: command,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required int sessionId,
                required int sequence,
                required String command,
                Value<int> rowid = const Value.absent(),
              }) => JournalEntriesCompanion.insert(
                sessionId: sessionId,
                sequence: sequence,
                command: command,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$JournalEntriesTable, JournalEntry>(table),
                  $$JournalEntriesTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({sessionId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (sessionId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.sessionId,
                        referencedTable: $$JournalEntriesTableReferences
                            ._sessionIdTable(db),
                        referencedColumn: $$JournalEntriesTableReferences
                            ._sessionIdTable(db)
                            .documentId,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$JournalEntriesTableProcessedTableManager =
    ProcessedTableManager<
      _$LibraryDatabase,
      $JournalEntriesTable,
      JournalEntry,
      $$JournalEntriesTableFilterComposer,
      $$JournalEntriesTableOrderingComposer,
      $$JournalEntriesTableAnnotationComposer,
      $$JournalEntriesTableCreateCompanionBuilder,
      $$JournalEntriesTableUpdateCompanionBuilder,
      (JournalEntry, $$JournalEntriesTableReferences),
      JournalEntry,
      PrefetchHooks Function({bool sessionId})
    >;
typedef $$PresetsTableCreateCompanionBuilder = PresetsCompanion Function({
  required String tool,
  required int slot,
  required String style,
  Value<int> rowid,
});
typedef $$PresetsTableUpdateCompanionBuilder = PresetsCompanion Function({
  Value<String> tool,
  Value<int> slot,
  Value<String> style,
  Value<int> rowid,
});

class $$PresetsTableFilterComposer
    extends Composer<_$LibraryDatabase, $PresetsTable> {
  $$PresetsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get tool => $composableBuilder(
    column: $table.tool,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get slot => $composableBuilder(
    column: $table.slot,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get style => $composableBuilder(
    column: $table.style,
    builder: (column) => ColumnFilters(column),
  );
}

class $$PresetsTableOrderingComposer
    extends Composer<_$LibraryDatabase, $PresetsTable> {
  $$PresetsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get tool => $composableBuilder(
    column: $table.tool,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get slot => $composableBuilder(
    column: $table.slot,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get style => $composableBuilder(
    column: $table.style,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$PresetsTableAnnotationComposer
    extends Composer<_$LibraryDatabase, $PresetsTable> {
  $$PresetsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get tool =>
      $composableBuilder(column: $table.tool, builder: (column) => column);

  GeneratedColumn<int> get slot =>
      $composableBuilder(column: $table.slot, builder: (column) => column);

  GeneratedColumn<String> get style =>
      $composableBuilder(column: $table.style, builder: (column) => column);
}

class $$PresetsTableTableManager
    extends
        RootTableManager<
          _$LibraryDatabase,
          $PresetsTable,
          PresetRow,
          $$PresetsTableFilterComposer,
          $$PresetsTableOrderingComposer,
          $$PresetsTableAnnotationComposer,
          $$PresetsTableCreateCompanionBuilder,
          $$PresetsTableUpdateCompanionBuilder,
          (
            PresetRow,
            BaseReferences<_$LibraryDatabase, $PresetsTable, PresetRow>,
          ),
          PresetRow,
          PrefetchHooks Function()
        > {
  $$PresetsTableTableManager(_$LibraryDatabase db, $PresetsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PresetsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PresetsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PresetsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> tool = const Value.absent(),
                Value<int> slot = const Value.absent(),
                Value<String> style = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PresetsCompanion(
                tool: tool,
                slot: slot,
                style: style,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String tool,
                required int slot,
                required String style,
                Value<int> rowid = const Value.absent(),
              }) => PresetsCompanion.insert(
                tool: tool,
                slot: slot,
                style: style,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$PresetsTable, PresetRow>(table),
                  BaseReferences<_$LibraryDatabase, $PresetsTable, PresetRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$PresetsTableProcessedTableManager =
    ProcessedTableManager<
      _$LibraryDatabase,
      $PresetsTable,
      PresetRow,
      $$PresetsTableFilterComposer,
      $$PresetsTableOrderingComposer,
      $$PresetsTableAnnotationComposer,
      $$PresetsTableCreateCompanionBuilder,
      $$PresetsTableUpdateCompanionBuilder,
      (PresetRow, BaseReferences<_$LibraryDatabase, $PresetsTable, PresetRow>),
      PresetRow,
      PrefetchHooks Function()
    >;
typedef $$BookmarksTableCreateCompanionBuilder = BookmarksCompanion Function({
  required int documentId,
  required int pageIndex,
  Value<String?> name,
  required DateTime createdAt,
  Value<int> rowid,
});
typedef $$BookmarksTableUpdateCompanionBuilder = BookmarksCompanion Function({
  Value<int> documentId,
  Value<int> pageIndex,
  Value<String?> name,
  Value<DateTime> createdAt,
  Value<int> rowid,
});

final class $$BookmarksTableReferences
    extends BaseReferences<_$LibraryDatabase, $BookmarksTable, BookmarkRow> {
  $$BookmarksTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $DocumentsTable _documentIdTable(_$LibraryDatabase db) =>
      db.documents.createAlias('bookmarks__document_id__documents__id');

  $$DocumentsTableProcessedTableManager get documentId {
    final $_column = $_itemColumn<int>('document_id')!;

    final manager = $$DocumentsTableTableManager(
      $_db,
      $_db.documents,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_documentIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$BookmarksTableFilterComposer
    extends Composer<_$LibraryDatabase, $BookmarksTable> {
  $$BookmarksTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get pageIndex => $composableBuilder(
    column: $table.pageIndex,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  $$DocumentsTableFilterComposer get documentId {
    final $$DocumentsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.documents,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$DocumentsTableFilterComposer(
            $db: $db,
            $table: $db.documents,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$BookmarksTableOrderingComposer
    extends Composer<_$LibraryDatabase, $BookmarksTable> {
  $$BookmarksTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get pageIndex => $composableBuilder(
    column: $table.pageIndex,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  $$DocumentsTableOrderingComposer get documentId {
    final $$DocumentsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.documents,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$DocumentsTableOrderingComposer(
            $db: $db,
            $table: $db.documents,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$BookmarksTableAnnotationComposer
    extends Composer<_$LibraryDatabase, $BookmarksTable> {
  $$BookmarksTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get pageIndex =>
      $composableBuilder(column: $table.pageIndex, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  $$DocumentsTableAnnotationComposer get documentId {
    final $$DocumentsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.documents,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$DocumentsTableAnnotationComposer(
            $db: $db,
            $table: $db.documents,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$BookmarksTableTableManager
    extends
        RootTableManager<
          _$LibraryDatabase,
          $BookmarksTable,
          BookmarkRow,
          $$BookmarksTableFilterComposer,
          $$BookmarksTableOrderingComposer,
          $$BookmarksTableAnnotationComposer,
          $$BookmarksTableCreateCompanionBuilder,
          $$BookmarksTableUpdateCompanionBuilder,
          (BookmarkRow, $$BookmarksTableReferences),
          BookmarkRow,
          PrefetchHooks Function({bool documentId})
        > {
  $$BookmarksTableTableManager(_$LibraryDatabase db, $BookmarksTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$BookmarksTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$BookmarksTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$BookmarksTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> documentId = const Value.absent(),
                Value<int> pageIndex = const Value.absent(),
                Value<String?> name = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => BookmarksCompanion(
                documentId: documentId,
                pageIndex: pageIndex,
                name: name,
                createdAt: createdAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required int documentId,
                required int pageIndex,
                Value<String?> name = const Value.absent(),
                required DateTime createdAt,
                Value<int> rowid = const Value.absent(),
              }) => BookmarksCompanion.insert(
                documentId: documentId,
                pageIndex: pageIndex,
                name: name,
                createdAt: createdAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$BookmarksTable, BookmarkRow>(table),
                  $$BookmarksTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({documentId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (documentId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.documentId,
                        referencedTable: $$BookmarksTableReferences
                            ._documentIdTable(db),
                        referencedColumn: $$BookmarksTableReferences
                            ._documentIdTable(db)
                            .id,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$BookmarksTableProcessedTableManager =
    ProcessedTableManager<
      _$LibraryDatabase,
      $BookmarksTable,
      BookmarkRow,
      $$BookmarksTableFilterComposer,
      $$BookmarksTableOrderingComposer,
      $$BookmarksTableAnnotationComposer,
      $$BookmarksTableCreateCompanionBuilder,
      $$BookmarksTableUpdateCompanionBuilder,
      (BookmarkRow, $$BookmarksTableReferences),
      BookmarkRow,
      PrefetchHooks Function({bool documentId})
    >;
typedef $$ColourLabelsTableCreateCompanionBuilder =
    ColourLabelsCompanion Function({Value<int> colour, required String label});
typedef $$ColourLabelsTableUpdateCompanionBuilder =
    ColourLabelsCompanion Function({Value<int> colour, Value<String> label});

class $$ColourLabelsTableFilterComposer
    extends Composer<_$LibraryDatabase, $ColourLabelsTable> {
  $$ColourLabelsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get colour => $composableBuilder(
    column: $table.colour,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get label => $composableBuilder(
    column: $table.label,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ColourLabelsTableOrderingComposer
    extends Composer<_$LibraryDatabase, $ColourLabelsTable> {
  $$ColourLabelsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get colour => $composableBuilder(
    column: $table.colour,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get label => $composableBuilder(
    column: $table.label,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ColourLabelsTableAnnotationComposer
    extends Composer<_$LibraryDatabase, $ColourLabelsTable> {
  $$ColourLabelsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get colour =>
      $composableBuilder(column: $table.colour, builder: (column) => column);

  GeneratedColumn<String> get label =>
      $composableBuilder(column: $table.label, builder: (column) => column);
}

class $$ColourLabelsTableTableManager
    extends
        RootTableManager<
          _$LibraryDatabase,
          $ColourLabelsTable,
          ColourLabelRow,
          $$ColourLabelsTableFilterComposer,
          $$ColourLabelsTableOrderingComposer,
          $$ColourLabelsTableAnnotationComposer,
          $$ColourLabelsTableCreateCompanionBuilder,
          $$ColourLabelsTableUpdateCompanionBuilder,
          (
            ColourLabelRow,
            BaseReferences<
              _$LibraryDatabase,
              $ColourLabelsTable,
              ColourLabelRow
            >,
          ),
          ColourLabelRow,
          PrefetchHooks Function()
        > {
  $$ColourLabelsTableTableManager(
    _$LibraryDatabase db,
    $ColourLabelsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ColourLabelsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ColourLabelsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ColourLabelsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<int> colour = const Value.absent(),
            Value<String> label = const Value.absent(),
          }) => ColourLabelsCompanion(colour: colour, label: label),
          createCompanionCallback: ({
            Value<int> colour = const Value.absent(),
            required String label,
          }) => ColourLabelsCompanion.insert(colour: colour, label: label),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ColourLabelsTable, ColourLabelRow>(table),
                  BaseReferences<
                    _$LibraryDatabase,
                    $ColourLabelsTable,
                    ColourLabelRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ColourLabelsTableProcessedTableManager =
    ProcessedTableManager<
      _$LibraryDatabase,
      $ColourLabelsTable,
      ColourLabelRow,
      $$ColourLabelsTableFilterComposer,
      $$ColourLabelsTableOrderingComposer,
      $$ColourLabelsTableAnnotationComposer,
      $$ColourLabelsTableCreateCompanionBuilder,
      $$ColourLabelsTableUpdateCompanionBuilder,
      (
        ColourLabelRow,
        BaseReferences<_$LibraryDatabase, $ColourLabelsTable, ColourLabelRow>,
      ),
      ColourLabelRow,
      PrefetchHooks Function()
    >;
typedef $$CustomStampsTableCreateCompanionBuilder =
    CustomStampsCompanion Function({
      required String stampText,
      required int addedAt,
      Value<int> rowid,
    });
typedef $$CustomStampsTableUpdateCompanionBuilder =
    CustomStampsCompanion Function({
      Value<String> stampText,
      Value<int> addedAt,
      Value<int> rowid,
    });

class $$CustomStampsTableFilterComposer
    extends Composer<_$LibraryDatabase, $CustomStampsTable> {
  $$CustomStampsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get stampText => $composableBuilder(
    column: $table.stampText,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get addedAt => $composableBuilder(
    column: $table.addedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$CustomStampsTableOrderingComposer
    extends Composer<_$LibraryDatabase, $CustomStampsTable> {
  $$CustomStampsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get stampText => $composableBuilder(
    column: $table.stampText,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get addedAt => $composableBuilder(
    column: $table.addedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$CustomStampsTableAnnotationComposer
    extends Composer<_$LibraryDatabase, $CustomStampsTable> {
  $$CustomStampsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get stampText =>
      $composableBuilder(column: $table.stampText, builder: (column) => column);

  GeneratedColumn<int> get addedAt =>
      $composableBuilder(column: $table.addedAt, builder: (column) => column);
}

class $$CustomStampsTableTableManager
    extends
        RootTableManager<
          _$LibraryDatabase,
          $CustomStampsTable,
          CustomStampRow,
          $$CustomStampsTableFilterComposer,
          $$CustomStampsTableOrderingComposer,
          $$CustomStampsTableAnnotationComposer,
          $$CustomStampsTableCreateCompanionBuilder,
          $$CustomStampsTableUpdateCompanionBuilder,
          (
            CustomStampRow,
            BaseReferences<
              _$LibraryDatabase,
              $CustomStampsTable,
              CustomStampRow
            >,
          ),
          CustomStampRow,
          PrefetchHooks Function()
        > {
  $$CustomStampsTableTableManager(
    _$LibraryDatabase db,
    $CustomStampsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$CustomStampsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$CustomStampsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$CustomStampsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> stampText = const Value.absent(),
                Value<int> addedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => CustomStampsCompanion(
                stampText: stampText,
                addedAt: addedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String stampText,
                required int addedAt,
                Value<int> rowid = const Value.absent(),
              }) => CustomStampsCompanion.insert(
                stampText: stampText,
                addedAt: addedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$CustomStampsTable, CustomStampRow>(table),
                  BaseReferences<
                    _$LibraryDatabase,
                    $CustomStampsTable,
                    CustomStampRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$CustomStampsTableProcessedTableManager =
    ProcessedTableManager<
      _$LibraryDatabase,
      $CustomStampsTable,
      CustomStampRow,
      $$CustomStampsTableFilterComposer,
      $$CustomStampsTableOrderingComposer,
      $$CustomStampsTableAnnotationComposer,
      $$CustomStampsTableCreateCompanionBuilder,
      $$CustomStampsTableUpdateCompanionBuilder,
      (
        CustomStampRow,
        BaseReferences<_$LibraryDatabase, $CustomStampsTable, CustomStampRow>,
      ),
      CustomStampRow,
      PrefetchHooks Function()
    >;

class $LibraryDatabaseManager {
  final _$LibraryDatabase _db;
  $LibraryDatabaseManager(this._db);
  $$DocumentsTableTableManager get documents =>
      $$DocumentsTableTableManager(_db, _db.documents);
  $$FoldersTableTableManager get folders =>
      $$FoldersTableTableManager(_db, _db.folders);
  $$OpenTabsTableTableManager get openTabs =>
      $$OpenTabsTableTableManager(_db, _db.openTabs);
  $$JournalSessionsTableTableManager get journalSessions =>
      $$JournalSessionsTableTableManager(_db, _db.journalSessions);
  $$JournalEntriesTableTableManager get journalEntries =>
      $$JournalEntriesTableTableManager(_db, _db.journalEntries);
  $$PresetsTableTableManager get presets =>
      $$PresetsTableTableManager(_db, _db.presets);
  $$BookmarksTableTableManager get bookmarks =>
      $$BookmarksTableTableManager(_db, _db.bookmarks);
  $$ColourLabelsTableTableManager get colourLabels =>
      $$ColourLabelsTableTableManager(_db, _db.colourLabels);
  $$CustomStampsTableTableManager get customStamps =>
      $$CustomStampsTableTableManager(_db, _db.customStamps);
}
