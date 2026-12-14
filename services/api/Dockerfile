# Small official Python image: fewer packages, fewer vulnerabilities for Trivy to find.
FROM python:3.12-slim

# Don't write .pyc files (the filesystem is read-only) and print logs straight away.
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /srv

# Apply Debian security fixes that are newer than the base image.
RUN apt-get update \
    && apt-get upgrade -y --no-install-recommends \
    && rm -rf /var/lib/apt/lists/*
    
# A normal user with no admin rights. The app never runs as root.
RUN useradd --create-home --uid 10001 app

# Install dependencies first, so Docker can reuse this layer when only code changes.
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt \
    && pip uninstall -y pip \
    && rm -rf /usr/local/lib/python3*/ensurepip

# Copy only the app code.
COPY fleet_api ./fleet_api

USER 10001

EXPOSE 8080

CMD ["uvicorn", "fleet_api.main:app", "--host", "0.0.0.0", "--port", "8080"]
