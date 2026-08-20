class User {
  final int id;
  final String username;
  final String? createdAt;

  const User({required this.id, required this.username, this.createdAt});

  factory User.fromJson(Map<String, dynamic> json) {
    return User(
      id: json['id'] as int,
      username: (json['username'] as String?) ?? '?',
      createdAt: json['created_at'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'username': username,
        'created_at': createdAt,
      };

  String get initial => username.isEmpty ? '?' : username[0].toUpperCase();
}
