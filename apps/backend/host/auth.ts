import { createRemoteJWKSet, errors, jwtVerify, type JWTVerifyGetKey } from "jose";
export interface AuthenticatedUser {
  readonly id: string;
  readonly sessionId?: string;
}

const uuidPattern =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export const isUuid = (value: string): boolean => uuidPattern.test(value);

export interface AccessTokenVerifier {
  verify(accessToken: string): Promise<AuthenticatedUser>;
}

export class InvalidAccessTokenError extends Error {
  constructor() {
    super("The access token is invalid.");
    this.name = "InvalidAccessTokenError";
  }
}
type CloudflareTracing = Pick<Tracing, "enterSpan">;

let cloudflareTracing: Promise<CloudflareTracing | undefined> | undefined;

const loadCloudflareTracing = (): Promise<CloudflareTracing | undefined> => {
  cloudflareTracing ??= import("cloudflare:workers")
    .then(({ tracing }) => tracing)
    .catch(() => undefined);
  return cloudflareTracing;
};

export interface SupabaseJwtVerifierConfiguration {
  readonly issuer: string;
  readonly jwksUrl: string;
  readonly audience?: string;
}

export class SupabaseJwtVerifier implements AccessTokenVerifier {
  private readonly jwks: JWTVerifyGetKey;

  constructor(
    private readonly configuration: SupabaseJwtVerifierConfiguration,
    jwks?: JWTVerifyGetKey,
  ) {
    this.jwks = jwks ?? createRemoteJWKSet(new URL(configuration.jwksUrl));
  }

  async verify(accessToken: string): Promise<AuthenticatedUser> {
    const tracing = await loadCloudflareTracing();
    if (tracing) {
      return tracing.enterSpan("auth.jwt.verify", () => this.verifyToken(accessToken));
    }
    return this.verifyToken(accessToken);
  }

  private async verifyToken(accessToken: string): Promise<AuthenticatedUser> {
    try {
      const result = await jwtVerify(accessToken, this.jwks, {
        issuer: this.configuration.issuer,
        audience: this.configuration.audience ?? "authenticated",
        algorithms: ["ES256", "RS256"],
        requiredClaims: ["exp"],
      });

      const { sub, role, session_id: sessionId } = result.payload;
      if (!sub || !isUuid(sub) || role !== "authenticated") {
        throw new InvalidAccessTokenError();
      }
      if (sessionId !== undefined && typeof sessionId !== "string") {
        throw new InvalidAccessTokenError();
      }

      return { id: sub, sessionId };
    } catch (error) {
      if (error instanceof InvalidAccessTokenError) throw error;
      // Reject bad credentials, but do not log the user out on a failed JWKS fetch.
      if (error instanceof errors.JWTExpired || error instanceof errors.JWTClaimValidationFailed ||
          error instanceof errors.JWTInvalid || error instanceof errors.JWSInvalid ||
          error instanceof errors.JOSEAlgNotAllowed || error instanceof errors.JOSENotSupported ||
          error instanceof errors.JWSSignatureVerificationFailed || error instanceof errors.JWKSNoMatchingKey) {
        throw new InvalidAccessTokenError();
      }
      throw new Error("Supabase signing keys unavailable.");
    }
  }
}

export const deriveSupabaseAuthConfiguration = (supabaseUrl: string) => {
  const projectUrl = new URL(supabaseUrl);
  const isLocalHttp =
    projectUrl.protocol === "http:" &&
    (projectUrl.hostname === "127.0.0.1" || projectUrl.hostname === "localhost");
  if (projectUrl.protocol !== "https:" && !isLocalHttp) {
    throw new Error("SUPABASE_URL must use HTTPS outside local development.");
  }
  const baseUrl = projectUrl.toString().replace(/\/$/, "");
  const issuer = `${baseUrl}/auth/v1`;
  return {
    issuer,
    jwksUrl: `${issuer}/.well-known/jwks.json`,
  };
};
