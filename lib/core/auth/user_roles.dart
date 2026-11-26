import '../../data/database/database.dart';

/// Account types: freelancer, client, admin, guest (browse without account).
const kAccountFreelancer = 'freelancer';
const kAccountClient = 'client';
const kAccountAdmin = 'admin';
const kAccountGuest = 'guest';

const kGuestEmail = 'guest@clivora.local';

/// Admin status is strictly derived from the server-backed profile role, never client email allowlists.
bool isAdminUser(User? user) {
  if (user == null) return false;
  return user.role == 'admin';
}

bool isSuperAdmin(User? user) {
  return isAdminUser(user);
}

bool isGuestEmail(String email) {
  final lower = email.toLowerCase();
  return lower == kGuestEmail || (lower.startsWith('guest_') && lower.endsWith('@clivora.local'));
}

bool isGuestUser(User? user) {
  if (user == null) return false;
  return isGuestEmail(user.email);
}

bool isFreelancerUser(User? user) {
  if (user == null) return false;
  if (isGuestUser(user)) return user.accountType != kAccountClient;
  return user.accountType == kAccountFreelancer || user.accountType == 'user';
}

bool isClientUser(User? user) {
  if (user == null) return false;
  return user.accountType == kAccountClient;
}

String accountTypeLabel(User? user) {
  if (user == null) return 'Guest';
  if (isGuestUser(user)) return 'Guest';
  if (isClientUser(user)) {
    return isAdminUser(user) ? 'Client (Admin)' : 'Client';
  }
  if (isFreelancerUser(user)) {
    return isAdminUser(user) ? 'Freelancer (Admin)' : 'Freelancer';
  }
  if (isAdminUser(user)) return 'Admin';
  return 'Freelancer';
}
