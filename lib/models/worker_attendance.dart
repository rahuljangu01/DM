class WorkerAttendance {
  final int? id;
  final int workerId;
  final String? workerName;
  final String date; // YYYY-MM-DD
  final String status; // 'present', 'absent', 'half_day', 'overtime'
  final double workedHours; // Default 12.0 for present, 0.0 for absent, 6.0 for half_day (Surat 12h shift basis)
  final double leaveHours;  // Default 0.0 for present, 12.0 for absent, 6.0 for half_day
  final double overtimeHours;
  final String? notes;
  final String createdAt;

  WorkerAttendance({
    this.id,
    required this.workerId,
    this.workerName,
    required this.date,
    this.status = 'present',
    double? workedHours,
    double? leaveHours,
    this.overtimeHours = 0.0,
    this.notes,
    String? createdAt,
  })  : workedHours = workedHours ??
            (status == 'present' || status == 'overtime'
                ? 12.0
                : (status == 'half_day' ? 6.0 : 0.0)),
        leaveHours = leaveHours ??
            (status == 'present' || status == 'overtime'
                ? 0.0
                : (status == 'half_day' ? 6.0 : 12.0)),
        createdAt = createdAt ?? DateTime.now().toIso8601String();

  String statusDisplay(bool isHindi) {
    switch (status) {
      case 'absent':
        return isHindi ? 'अनुपस्थित (A)' : 'Absent (A)';
      case 'half_day':
        return isHindi ? 'हाफ डे (H)' : 'Half Day (H)';
      case 'overtime':
        return isHindi ? 'ओवरटाइम (OT)' : 'Overtime (OT)';
      case 'present':
      default:
        return isHindi ? 'उपस्थित (P)' : 'Present (P)';
    }
  }

  String hoursDisplay(bool isHindi) {
    final whStr = workedHours.toStringAsFixed(workedHours.truncateToDouble() == workedHours ? 0 : 1);
    final lhStr = leaveHours.toStringAsFixed(leaveHours.truncateToDouble() == leaveHours ? 0 : 1);

    if (status == 'absent') {
      return isHindi ? '0 Hr ड्यूटी (12 Hr छुट्टी)' : '0 Hr Duty (12 Hr Leave)';
    } else if (status == 'half_day') {
      return isHindi
          ? '$whStr Hr ड्यूटी ($lhStr Hr छुट्टी)'
          : '$whStr Hr Duty ($lhStr Hr Leave)';
    } else if (overtimeHours > 0) {
      final otStr = overtimeHours.toStringAsFixed(overtimeHours.truncateToDouble() == overtimeHours ? 0 : 1);
      return isHindi ? '12 Hr + $otStr Hr OT' : '12 Hr + $otStr Hr OT';
    } else {
      return isHindi ? '12 Hr पूरी ड्यूटी' : '12 Hr Full Duty';
    }
  }

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'worker_id': workerId,
      'date': date,
      'status': status,
      'worked_hours': workedHours,
      'leave_hours': leaveHours,
      'overtime_hours': overtimeHours,
      'notes': notes,
      'created_at': createdAt,
    };
  }

  factory WorkerAttendance.fromMap(Map<String, dynamic> map, [String? workerName]) {
    final status = map['status'] as String? ?? 'present';
    final defaultWorked = status == 'present' || status == 'overtime'
        ? 12.0
        : (status == 'half_day' ? 6.0 : 0.0);
    final defaultLeave = status == 'present' || status == 'overtime'
        ? 0.0
        : (status == 'half_day' ? 6.0 : 12.0);

    return WorkerAttendance(
      id: map['id'] as int?,
      workerId: map['worker_id'] as int,
      workerName: workerName ?? map['worker_name'] as String?,
      date: map['date'] as String,
      status: status,
      workedHours: (map['worked_hours'] as num?)?.toDouble() ?? defaultWorked,
      leaveHours: (map['leave_hours'] as num?)?.toDouble() ?? defaultLeave,
      overtimeHours: (map['overtime_hours'] as num?)?.toDouble() ?? 0.0,
      notes: map['notes'] as String?,
      createdAt: map['created_at'] as String?,
    );
  }
}
