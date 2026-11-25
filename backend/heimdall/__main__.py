import uvicorn

from .config import Settings


def main():
    settings = Settings.from_env()
    uvicorn.run("heimdall.main:app", host=settings.api_host, port=settings.api_port,
                workers=1, access_log=False, proxy_headers=False)


if __name__ == "__main__":
    main()
