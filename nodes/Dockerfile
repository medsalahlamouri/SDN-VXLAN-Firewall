FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       openvswitch-switch \
       iproute2 \
       iputils-ping \
    && rm -rf /var/lib/apt/lists/*

COPY init-sdn.sh /usr/local/bin/init-sdn.sh
RUN chmod +x /usr/local/bin/init-sdn.sh

CMD ["/usr/local/bin/init-sdn.sh"]
