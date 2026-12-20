# Use a specific version tag — never use :latest in production images
# Pin to a digest for full reproducibility in a real pipeline
FROM python:3.12-slim
 
# Metadata labels — useful for image provenance and scanning
LABEL org.opencontainers.image.source="https://github.com/your-org/container-pipeline"
LABEL org.opencontainers.image.description="Container pipeline demo application"
 
# Set working directory
WORKDIR /app
 
# Install dependencies as a separate layer for cache efficiency
COPY app/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
 
# Copy application code
COPY app/ .
 
# Create a non-root user — running as root inside a container is a CIS finding
RUN addgroup --system appgroup && \
    adduser --system --ingroup appgroup appuser
 
# Change ownership of the app directory to the non-root user
RUN chown -R appuser:appgroup /app
 
# Switch to non-root user
USER appuser
 
# Expose the application port
EXPOSE 8080
 
# Health check — used by container orchestrators to determine readiness
HEALTHCHECK --interval=30s --timeout=5s --start-period=5s --retries=3 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://localhost:8080/')"
 
CMD ["python", "app.py"]
