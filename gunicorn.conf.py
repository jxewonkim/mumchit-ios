import os


bind = f"0.0.0.0:{int(os.environ.get('PORT', '8080'))}"
workers = 1
worker_class = "gthread"
threads = 9
timeout = 45
graceful_timeout = 45
keepalive = 5
# 프로세스 메모리에 있는 토큰·전역 캐시·rate limit 상태를 요청 수로 리셋하지 않는다.
max_requests = 0
limit_request_line = 512
limit_request_fields = 20
limit_request_field_size = 2_048
# 앱이 IP를 제외한 구조화 요청 로그를 남기므로 Gunicorn 기본 access log는 끈다.
accesslog = None
errorlog = "-"
loglevel = "info"
capture_output = True
worker_tmp_dir = "/tmp"
control_socket_disable = True
