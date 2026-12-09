# BagsakAni backend image for Cloudflare Containers (see ../deploy_cf).
# Cloudflare runs linux/amd64, so build with --platform linux/amd64.
FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PORT=8080

WORKDIR /app
COPY requirements.txt .
RUN pip install -r requirements.txt

COPY . .
# collectstatic needs no database or secrets; a throwaway key is enough here.
RUN SECRET_KEY=build-only DEBUG=False ALLOWED_HOSTS=localhost python manage.py collectstatic --no-input \
    && useradd --create-home --uid 1000 app && chown -R app /app
USER app

EXPOSE 8080
CMD ["sh", "deploy/container_start.sh"]
