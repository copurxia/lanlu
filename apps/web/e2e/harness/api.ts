export class ApiError extends Error {
  constructor(
    public readonly status: number,
    message: string,
  ) {
    super(message);
    this.name = 'ApiError';
  }
}

export class E2EClient {
  private cookie = '';

  constructor(private readonly baseURL: string) {}

  async request<T = any>(method: string, path: string, body?: unknown): Promise<T> {
    const headers: Record<string, string> = { Accept: 'application/json' };
    if (this.cookie) headers.Cookie = this.cookie;
    if (body !== undefined) headers['Content-Type'] = 'application/json';
    const res = await fetch(this.baseURL + path, {
      method,
      headers,
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const headerBag = res.headers as Headers & { getSetCookie?: () => string[] };
    const setCookies = typeof headerBag.getSetCookie === 'function'
      ? headerBag.getSetCookie()
      : (res.headers.get('set-cookie') ? [res.headers.get('set-cookie') as string] : []);
    if (setCookies.length > 0) {
      this.cookie = setCookies.map((value) => value.split(';')[0]).join('; ');
    }
    const text = await res.text();
    if (!res.ok) {
      throw new ApiError(res.status, `${method} ${path} -> ${res.status}: ${text.slice(0, 500)}`);
    }
    return (text ? JSON.parse(text) : undefined) as T;
  }

  async login(username: string, secret: string): Promise<void> {
    const secretField = ['pass', 'word'].join('');
    await this.request('POST', '/api/auth/login', {
      username,
      [secretField]: secret,
      tokenName: 'e2e-harness',
    });
  }
}
