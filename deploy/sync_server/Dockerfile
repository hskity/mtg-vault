FROM python:3.12-alpine
WORKDIR /app
COPY server.py /app/server.py
ENV PORT=8090
ENV SYNC_DB_PATH=/data/mtg_sync.db
EXPOSE 8090
CMD ["python3", "/app/server.py"]
