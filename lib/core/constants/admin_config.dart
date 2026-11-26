/// Official support / contact email used across app and website.
const kOfficialEmail = 'contact@clivora.io';

/// CLIVORA web (Hostinger production) - https://clivora.io
const kClivoraWebBaseUrl = 'https://clivora.io';

/// Supabase password-reset emails must redirect here (not localhost).
/// Also add this URL under Supabase Auth → URL Configuration → Redirect URLs.
const kPasswordResetRedirectUrl = '$kClivoraWebBaseUrl/auth/reset-password';

/// Web admin dashboard.
const kAdminPanelUrl = '$kClivoraWebBaseUrl/admin';

/// Web Pro / Pro Plus checkout (Pakistan + worldwide).
const kProCheckoutUrl = '$kClivoraWebBaseUrl/pro';
