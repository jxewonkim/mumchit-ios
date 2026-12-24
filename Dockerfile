FROM python:3.13-slim@sha256:9d2e5553305c7c7b0097999bb17187c69b921ccd6bc9d40e4bb5ebe652c00285

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    MUMCHIT_PRODUCTION=1 \
    PORT=8080 \
    NO_PROXY=127.0.0.1,localhost \
    no_proxy=127.0.0.1,localhost

WORKDIR /app

RUN addgroup --system --gid 10001 mumchit \
    && adduser --system --uid 10001 --ingroup mumchit --no-create-home mumchit

COPY requirements.txt /app/requirements.txt
RUN pip install --no-cache-dir --requirement /app/requirements.txt

COPY --chown=root:root server.py gunicorn.conf.py market_events.json /app/
RUN chmod 0444 /app/server.py /app/gunicorn.conf.py /app/requirements.txt /app/market_events.json

USER 10001:10001

EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
    CMD python -c 'import os, urllib.request; urllib.request.urlopen("http://127.0.0.1:" + os.environ.get("PORT", "8080") + "/healthz", timeout=2).close()'

CMD ["gunicorn", "--config", "gunicorn.conf.py", "server:create_wsgi_app()"]
