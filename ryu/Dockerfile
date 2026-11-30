FROM python:3.11-slim-bookworm

# The last Ryu release on PyPI (4.34, 2020) does not start on Python >= 3.10
# because it requires an old eventlet. The final upstream commit supports newer
# eventlet releases, so Ryu is installed from that commit and its dependencies
# are pinned in requirements.txt. setuptools < 58 is required by Ryu's setup.py.
ARG RYU_COMMIT=d6cda4f427ff8de82b94c58aa826824a106014c2

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PBR_VERSION=4.34

COPY requirements.txt /tmp/requirements.txt

RUN pip install setuptools==57.5.0 wheel==0.45.1 \
    && pip install -r /tmp/requirements.txt \
    && pip install --no-build-isolation --no-deps \
       "https://github.com/faucetsdn/ryu/archive/${RYU_COMMIT}.tar.gz" \
    && rm /tmp/requirements.txt \
    && useradd --system --uid 10001 --no-create-home ryu

USER 10001

# 6653: OpenFlow channel, 8080: REST API (ofctl_rest)
EXPOSE 6653 8080

CMD ["ryu-manager", \
     "--ofp-tcp-listen-port", "6653", \
     "--wsapi-port", "8080", \
     "ryu.app.simple_switch_13", \
     "ryu.app.ofctl_rest"]
