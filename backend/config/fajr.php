<?php

return [
    /*
    |--------------------------------------------------------------------------
    | Post-Quantum Audit Chain Signing Seed (NIST FIPS 204 ML-DSA-65)
    |--------------------------------------------------------------------------
    | 64-character hex string (32 random bytes). Cached safely via `config:cache`.
    */
    'pqc_audit_seed_hex' => env('FAJR_PQC_AUDIT_SEED_HEX'),

    /*
    |--------------------------------------------------------------------------
    | Firebase Cloud Messaging (HTTP v1)
    |--------------------------------------------------------------------------
    */
    'firebase' => [
        'project_id' => env('FIREBASE_PROJECT_ID'),
        'fcm_access_token' => env('FIREBASE_FCM_ACCESS_TOKEN'),
    ],

    /*
    |--------------------------------------------------------------------------
    | Stealth Admin Console Cryptographic Gate Key
    |--------------------------------------------------------------------------
    | When non-empty (required in production), every `/api/v1/admin/*` request
    | and Super Admin web login must present a matching `X-Fajr-Admin-Gate`
    | header, or the server silently responds with 404 Not Found.
    */
    'admin_gate_key' => env('FAJR_ADMIN_GATE_KEY'),

    /*
    |--------------------------------------------------------------------------
    | Bootstrap Super Admin Seeder Credentials
    |--------------------------------------------------------------------------
    */
    'seed_admin' => [
        'email' => env('SEED_ADMIN_EMAIL', 'admin@example.com'),
        'password' => env('SEED_ADMIN_PASSWORD', 'ChangeMeLocal123!'),
        'name' => env('SEED_ADMIN_NAME', 'مدير النظام العام'),
    ],
];
