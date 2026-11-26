/// Example non-secret admin configuration for local development.
/// Privilege checks are resolved from Supabase `profiles.role` rather than hardcoded emails.
library;

const kClivoraWebBaseUrl = 'https://clivora.example.com';
const kAdminPanelUrl = '$kClivoraWebBaseUrl/admin';
