# Container App agent with web chat (linux/amd64, port 8000).
FROM mcr.microsoft.com/azurelinux/base/python:3.12
WORKDIR /app
COPY requirements.txt .
RUN (python3 -m pip --version || python3 -m ensurepip --upgrade) && python3 -m pip install --no-cache-dir -r requirements.txt
COPY app.py .
COPY static ./static
ENV PYTHONUNBUFFERED=1
EXPOSE 8000
CMD ["python3", "-m", "uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8000"]
