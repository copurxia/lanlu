export type { ApiEnvelope } from './common';

export type AuthUser = {
  id: number;
  username: string;
  isAdmin?: boolean;
  avatarAssetId?: number;
};

export type AdminUser = {
  id: number;
  username: string;
  isAdmin: boolean;
  createdAt?: string;
};

export type TokenPermission = {
  key: string;
  label: string;
  label_en?: string;
  description?: string;
  description_en?: string;
};

export type AuthToken = {
  id: number;
  name: string;
  prefix: string;
  createdAt?: string;
  lastUsedAt?: string;
  lastUsedIp?: string;
  userAgent?: string;
  expiresAt?: string;
  permissions?: string[];
  token?: string; // only returned once on create/login/register
};

export type AuthLoginPendingTotp = {
  requiresTotp: true;
  challengeId: string;
  methods: string[];
};

export type AuthSession = {
  id: number;
  name: string;
  prefix: string;
  createdAt?: string;
  lastUsedAt?: string;
  lastUsedIp?: string;
  userAgent?: string;
  expiresAt?: string;
  current?: boolean;
};

export type PasskeyCredential = {
  id: number;
  name: string;
  credentialId: string;
  algorithm: string;
  transports: string[];
  userVerified: boolean;
  backupEligible: boolean;
  backupState: boolean;
  createdAt: string;
  lastUsedAt: string;
};

export type TotpStatus = {
  enabled: boolean;
  credentialName?: string;
  createdAt?: string;
  recoveryCodesRemaining: number;
};

export type TotpEnrollmentPayload = {
  challengeId: string;
  secret: string;
  manualEntryKey: string;
  otpauthUri: string;
  issuer: string;
  accountName: string;
};
