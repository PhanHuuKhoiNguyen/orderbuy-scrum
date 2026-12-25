# Orderbuy Scrum

Mã ứng dụng QROS từ [lequochuy05/order_by_qr](https://github.com/lequochuy05/order_by_qr/tree/fb6b85a17e0c20fb90127009b4f7641e8141ee94). Bản này giữ mã ứng dụng và test, tách CI khỏi cấu hình triển khai. Xem thêm [frontend](frontend/README.md) và [backend](backend/README.md).

## Jenkins trên Kubernetes

Tạo hai job Pipeline script from SCM với URL https://github.com/PhanHuuKhoiNguyen/orderbuy-scrum.git và nhánh */main. Dùng Jenkins Kubernetes Plugin với cloud tên `kubernetes`. Chọn đúng Script Path ở thư mục gốc.

| Job | Script Path | Các bước |
|---|---|---|
| order-qr-frontend-ci | Jenkinsfile.frontend | npm ci, lint, build Vite |
| order-qr-backend-ci | Jenkinsfile.backend | Maven clean package bằng JDK 25 |

Chạy tuần tự lần đầu để kiểm tra sức chứa worker. Hai job độc lập với thư viện Repair Shop. Hai pipeline bỏ qua unit test. Build chạy trên agent không có credentials Harbor. Jenkins chuyển artifact đã build sang Pod Kaniko bằng stash. Cần đủ dung lượng cho JAR trên Jenkins và image trên worker.

Mỗi lần chạy thành công trên main tự động đẩy image lên Harbor. Để xuất bản, tạo project private `order-qr-dev` tại `harbor.phanhuukhoinguyen.id.vn` và Jenkins Username/Password credential `order-qr-harbor` cho robot có quyền pull/push riêng project. Chỉ cấp credential cho job tin cậy, giới hạn người được sửa main và job. Cấu hình webhook hoặc Poll SCM riêng để kích hoạt job khi có commit. Stage publish yêu cầu HEAD khớp origin/main tại lúc checkout. Tên image là `order-qr-dev/frontend:ci-<build>-<sha>` hoặc `order-qr-dev/backend:ci-<build>-<sha>`. Xem image.txt và digest.txt trong build artifacts. Không tự cập nhật GitOps.

## Build thủ công từ thư mục gốc

Dockerfile chỉ đóng gói artifact. Build ứng dụng trước bằng Node 22 và Maven 3.9.x với JDK 25.

```bash
set -e
(cd frontend && npm ci && npm run lint && npm test && VITE_API_URL=/api/v1 VITE_WS_URL=/ws npm run build)
mvn -B -ntp -f backend/pom.xml clean package
docker build -t order-qr-frontend:local ./frontend
docker build -t order-qr-backend:local ./backend
```

Dùng `mvn -f backend/pom.xml verify` trên môi trường có Docker cho các bài kiểm thử tích hợp Testcontainers. Không gắn Docker socket của worker vào Jenkins agent.

## Traefik và cấu hình runtime

Cả hai image chạy non-root, cổng 8080. Với cùng một hostname HTTPS, chuyển /api/v1 và /ws (kể cả các đường dẫn con của SockJS) đến backend, giữ nguyên prefix. Chuyển / đến frontend. Caddy chỉ phục vụ dist và fallback index.html cho route SPA. Nếu API trả 404 từ Caddy, kiểm tra quy tắc Traefik.

Backend cần PostgreSQL, Redis, biến URL HTTPS và các khóa ứng dụng theo .env.example và backend/src/main/resources/application-prod.yml. Cấu hình qua Secret và ConfigMap riêng. Chọn REDIS_SSL_ENABLED theo Redis thực tế. Không commit .env thật. Kiểm tra /actuator/health/readiness nội bộ trước khi mở traffic. Bộ manifest và hướng dẫn triển khai nằm tại [deploy/order-qr](deploy/order-qr/README.md).
