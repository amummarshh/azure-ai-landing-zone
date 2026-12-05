# Foundry hosted agent (linux/amd64; Foundry sends Responses-protocol requests to port 8088).
FROM mcr.microsoft.com/azurelinux/base/python:3.12
WORKDIR /app
COPY requirements.txt .
RUN (python3 -m pip --version || python3 -m ensurepip --upgrade) && python3 -m pip install --no-cache-dir -r requirements.txt
COPY main.py .
ENV PYTHONUNBUFFERED=1 PYTHONNOUSERSITE=1
EXPOSE 8088
CMD ["python3", "main.py"]
