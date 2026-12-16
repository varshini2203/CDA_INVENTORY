// lib/constants/drone_service_options.dart

const List<String> kServiceTypes = [
  'Drone Service',
  'Battery Service',
  'Motor Repair',
  'Propeller Replacement',
  'Firmware Update',
  'Full Maintenance',
  'Calibration',
  'Pre-Flight Inspection',
  'Camera / Gimbal Repair',
  'Frame Repair',
  'Other',
];

const List<String> kServiceStatuses = [
  'Scheduled',
  'In Progress',
  'Completed',
  'Cancelled',
];

const Map<String, String> kServiceStatusLabels = {
  'Scheduled': 'Scheduled',
  'In Progress': 'Drone In',
  'Completed': 'Handed Over',
  'Cancelled': 'Cancelled',
};

const Map<String, String> kServiceStatusLongLabels = {
  'Scheduled': 'Scheduled',
  'In Progress': 'Drone Service In',
  'Completed': 'Completed — Handed Over to Customer',
  'Cancelled': 'Cancelled',
};

const List<String> kServicePriorities = ['Low', 'Normal', 'High', 'Urgent'];

// ── Service location (manual) ───────────────────────────────────────────
const String kLocationShop = 'At Shop';
const String kLocationOther = 'Other';
const List<String> kServiceLocationTypes = [kLocationShop, kLocationOther];
const Map<String, String> kServiceLocationLabels = {
  kLocationShop: 'At Shop',
  kLocationOther: 'Other (type manually)',
};

// ── Handover types (both end the visit and both stamp the out time) ─────
const String kHandoverCompleted = 'Completed';
const String kHandoverReturned = 'Returned';
const List<String> kHandoverTypes = [kHandoverCompleted, kHandoverReturned];
const Map<String, String> kHandoverLabels = {
  kHandoverCompleted: 'Complete / Handover',
  kHandoverReturned: 'Return / Handover',
};
const Map<String, String> kHandoverHints = {
  kHandoverCompleted: 'Service finished — drone handed over to the customer',
  kHandoverReturned: 'Drone returned to the customer without completing service',
};

// ── Payment ─────────────────────────────────────────────────────────────
const List<String> kPaymentStatuses = ['Unpaid', 'Partial', 'Paid'];