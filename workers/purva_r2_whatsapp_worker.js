/**
 * Purva Enterprises Cloudflare Worker: R2 Photo Storage + Official Meta WhatsApp Cloud API Proxy
 *
 * Bindings & Secrets in Cloudflare Workers -> Settings -> Variables & Secrets:
 *   - R2 Bucket binding: BUCKET  (pointing to your existing R2 photo bucket)
 *   - Secret: UPLOAD_SECRET       (already set to "purva_r2_upload_2026")
 *   - Secret: WHATSAPP_PHONE_ID   (Meta WhatsApp Business Phone Number ID, e.g. "123456789012345")
 *   - Secret: WHATSAPP_TOKEN      (Meta Permanent System User Access Token "EAA...")
 */
export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const corsHeaders = {
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Methods': 'GET, PUT, POST, DELETE, OPTIONS',
      'Access-Control-Allow-Headers': 'Content-Type, x-purva-key',
    };

    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: corsHeaders });
    }

    const secretOk = () =>
      (request.headers.get('x-purva-key') || '').trim() ===
      String(env.UPLOAD_SECRET || '').trim();

    if (url.pathname === '/health') {
      return jsonResponse(
        {
          ok: true,
          bucket: Boolean(env.BUCKET),
          whatsapp: Boolean(env.WHATSAPP_TOKEN && env.WHATSAPP_PHONE_ID),
        },
        200,
        corsHeaders,
      );
    }

    if (url.pathname === '/whatsapp/health') {
      return jsonResponse(
        {
          ok: Boolean(env.WHATSAPP_TOKEN && env.WHATSAPP_PHONE_ID),
          configured: Boolean(env.WHATSAPP_TOKEN && env.WHATSAPP_PHONE_ID),
          phoneIdSet: Boolean(env.WHATSAPP_PHONE_ID),
          tokenSet: Boolean(env.WHATSAPP_TOKEN),
        },
        200,
        corsHeaders,
      );
    }

    if (url.pathname === '/whatsapp/receipt' || url.pathname === '/whatsapp/send') {
      if (request.method !== 'POST') {
        return jsonResponse({ ok: false, error: 'Method not allowed' }, 405, corsHeaders);
      }
      if (!secretOk()) {
        return jsonResponse({ ok: false, error: 'Unauthorized' }, 401, corsHeaders);
      }
      if (!env.WHATSAPP_TOKEN || !env.WHATSAPP_PHONE_ID) {
        return jsonResponse(
          {
            ok: false,
            error: 'Missing WHATSAPP_PHONE_ID or WHATSAPP_TOKEN secret on Cloudflare Worker',
          },
          503,
          corsHeaders,
        );
      }

      try {
        const body = await request.json();
        const to = String(body.to || '').replace(/[^0-9]/g, '');
        if (to.length < 10) {
          return jsonResponse({ ok: false, error: 'Invalid recipient phone' }, 400, corsHeaders);
        }

        const templateName = String(body.templateName || 'purva_payment_receipt').trim();
        const templateLang = String(body.templateLang || 'en').trim();
        const params = Array.isArray(body.parameters)
          ? body.parameters.map((p) => ({ type: 'text', text: String(p ?? '-') }))
          : [];

        const metaPayload = {
          messaging_product: 'whatsapp',
          recipient_type: 'individual',
          to,
          type: 'template',
          template: {
            name: templateName,
            language: { code: templateLang },
            ...(params.length > 0
              ? {
                  components: [
                    {
                      type: 'body',
                      parameters: params,
                    },
                  ],
                }
              : {}),
          },
        };

        const metaRes = await fetch(
          `https://graph.facebook.com/v22.0/${encodeURIComponent(env.WHATSAPP_PHONE_ID)}/messages`,
          {
            method: 'POST',
            headers: {
              Authorization: `Bearer ${env.WHATSAPP_TOKEN}`,
              'Content-Type': 'application/json',
            },
            body: JSON.stringify(metaPayload),
          },
        );
        const metaData = await metaRes.json().catch(() => ({}));
        if (!metaRes.ok) {
          return jsonResponse(
            {
              ok: false,
              status: metaRes.status,
              error: metaData?.error?.message || `Meta API HTTP ${metaRes.status}`,
              details: metaData,
            },
            metaRes.status,
            corsHeaders,
          );
        }

        const messageId = metaData?.messages?.[0]?.id || null;
        return jsonResponse({ ok: true, messageId, to }, 200, corsHeaders);
      } catch (err) {
        return jsonResponse(
          { ok: false, error: err?.message || 'WhatsApp send failed' },
          500,
          corsHeaders,
        );
      }
    }

    // --- Existing R2 Object Routes ---
    const key = url.pathname.replace(/^\/+/, '').trim();
    if (!key) {
      return jsonResponse({ ok: false, error: 'Missing object key' }, 400, corsHeaders);
    }
    if (!env.BUCKET) {
      return jsonResponse({ ok: false, error: 'Missing BUCKET binding' }, 503, corsHeaders);
    }

    if (request.method === 'GET' || request.method === 'HEAD') {
      const obj = await env.BUCKET.get(key);
      if (!obj) {
        return new Response('Not found', { status: 404, headers: corsHeaders });
      }
      const headers = new Headers(corsHeaders);
      obj.writeHttpMetadata(headers);
      headers.set('etag', obj.httpEtag);
      headers.set('Cache-Control', 'public, max-age=31536000, immutable');
      return new Response(request.method === 'HEAD' ? null : obj.body, { headers });
    }

    if (request.method === 'PUT') {
      if (!secretOk()) {
        return jsonResponse({ ok: false, error: 'Unauthorized' }, 401, corsHeaders);
      }
      const contentType = request.headers.get('Content-Type') || 'image/jpeg';
      await env.BUCKET.put(key, request.body, {
        httpMetadata: { contentType },
      });
      const publicUrl = `${url.origin}/${key}?v=${Date.now()}`;
      return jsonResponse({ ok: true, key, url: publicUrl }, 200, corsHeaders);
    }

    if (request.method === 'DELETE') {
      if (!secretOk()) {
        return jsonResponse({ ok: false, error: 'Unauthorized' }, 401, corsHeaders);
      }
      await env.BUCKET.delete(key);
      return jsonResponse({ ok: true, deleted: key }, 200, corsHeaders);
    }

    return new Response('Method not allowed', { status: 405, headers: corsHeaders });
  },
};

function jsonResponse(payload, status, extraHeaders) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: {
      'Content-Type': 'application/json',
      ...extraHeaders,
    },
  });
}
