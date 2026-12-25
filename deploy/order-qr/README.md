# Triển khai OrderBuy trên Kubernetes

Các lệnh dưới chạy bằng Bash trên VPS, trong thư mục chứa các file này. Namespace được chọn là `order-qr`, Harbor project là `order-qr-dev`. Đây là hai tên riêng biệt.

## Thành phần

| File | Nội dung |
|---|---|
| namespace.yaml | Namespace order-qr |
| config.yaml | ConfigMap runtime, URL HTTPS và địa chỉ PostgreSQL/Redis nội bộ |
| create-secrets.py | Tạo harbor-pull và qr-runtime bằng nhập ẩn trong terminal |
| data.yaml | PostgreSQL 16 và Redis 7 StatefulSet, PVC, Service, init DB, NetworkPolicy |
| apps.yaml | Hai Deployment và Service nội bộ. Dùng release.sh để gắn tag trước khi apply |
| release.sh | Render hai image chính xác rồi apply và đợi rollout |
| ingress.yaml | Traefik, TLS và domain orderbuy.phanhuukhoinguyen.id.vn |

## 1. Kiểm tra cụm

```bash
kubectl config current-context
kubectl get nodes
kubectl get sc local-path
kubectl get clusterissuer letsencrypt-prod
kubectl apply -f namespace.yaml
```

DNS domain phải trỏ tới đầu vào Traefik. Cổng 80 cần phục vụ HTTP-01 của cert-manager, cổng 443 cần truy cập được. Bộ này giả định Traefik và ClusterIssuer đang chạy như cụm hiện tại.

## 2. Tạo Secret

Robot pull trong project order-qr-dev chỉ cần quyền Repository Pull. Nhập đầy đủ username lấy từ Harbor, ví dụ `robot$order-qr-dev+k8spull`. Token này có thể khác robot Jenkins dùng để push.

```bash
python3 create-secrets.py
kubectl -n order-qr get secret harbor-pull qr-runtime
```

Script tạo Secret loại kubernetes.io/dockerconfigjson cho harbor-pull. Mật khẩu DB, PostgreSQL admin, Redis, JWT và QR được sinh ngẫu nhiên, riêng biệt. Nhập PayOS và Cloudinary thật trong terminal. Email có thể bỏ trống để triển khai ban đầu nhưng các chức năng gửi thư sẽ cần cấu hình hợp lệ. Gemini tắt mặc định.

Script giữ nguyên Secret đã tồn tại để không đổi mật khẩu của PVC đã khởi tạo. Không xóa qr-runtime để chạy lại khi đã có dữ liệu. Thay đổi mật khẩu DB phải thực hiện đồng thời trong PostgreSQL và Secret. Không gửi token lên chat hoặc Git.

Backend tham chiếu harbor-pull trong cùng namespace. Secret ở namespace jenkins không dùng trực tiếp được cho order-qr.

## 3. Chạy PostgreSQL và Redis

```bash
kubectl -n order-qr apply --dry-run=server -f config.yaml -f data.yaml
kubectl -n order-qr apply -f config.yaml -f data.yaml
kubectl -n order-qr rollout status statefulset/postgres --timeout=5m
kubectl -n order-qr rollout status statefulset/redis --timeout=5m
kubectl -n order-qr get pods,pvc
```

PostgreSQL có PVC 5Gi, Redis có PVC 1Gi và AOF. Redis giữ refresh token ngoài cache nên cũng dùng lưu trữ bền vững. App dùng role qros, còn postgres dùng cho quản trị. Init script tạo role qros và extension pg_trgm trên PVC mới.

NetworkPolicy chỉ cho Pod backend trong namespace truy cập hai Pod dữ liệu. Không expose DB hoặc Redis qua Ingress/NodePort. Kubernetes exec trong Pod PostgreSQL vẫn dùng để quản trị được.

Mặc định dùng **database mới**, Flyway trong backend sẽ tạo schema lúc khởi động. Không tự import qros_demo.sql, không tạo tài khoản admin mặc định trong prod. Nếu cần dữ liệu demo và tài khoản có sẵn, phải restore bản dump đã kiểm tra vào DB trống **trước bước 4**. Dump phải tương thích migration hiện tại và quyền sở hữu qros. Không dùng baseline-on-migrate để bỏ qua lỗi migration. Không restore đè DB đã có dữ liệu.

## 4. Chạy hai image đã build

Mở artifact image.txt của từng Jenkins job hoặc xem tag tương ứng trên Harbor. Hai job có số build khác nhau nên không mặc định dùng chung tag. Không có tag latest do pipeline tự tạo.

```bash
read -rp 'Frontend tag trong Harbor: ' FRONTEND_TAG
read -rp 'Backend tag trong Harbor: ' BACKEND_TAG
bash release.sh "$FRONTEND_TAG" "$BACKEND_TAG"
```

Script cũng chấp nhận sha256 đầy đủ lấy từ digest.txt. Không chạy apply apps.yaml trực tiếp vì file này là mẫu chưa gắn tag. Backend startupProbe chờ tối đa khoảng 4 phút sau khi container chạy để DB migration hoàn tất. Readiness kiểm tra cả DB và Redis. Liveness chỉ kiểm tra ứng dụng để tránh restart dây chuyền do DB tạm gián đoạn.

Hai Deployment mặc định 1 replica và Recreate nhằm giảm áp lực RAM của cụm lab. Khi cập nhật sẽ có gián đoạn ngắn. Cần khoảng 864Mi RAM requests cho toàn bộ ứng dụng, chưa kể các workload khác. Kiểm tra dung lượng worker trước khi pull image mới.

## 5. Mở domain

```bash
kubectl -n order-qr apply -f ingress.yaml
kubectl -n order-qr get ingress,certificate
kubectl -n order-qr wait --for=condition=Ready certificate/order-qr-tls --timeout=5m
curl -I https://orderbuy.phanhuukhoinguyen.id.vn/
```

Đường đi `/api/v1` và `/ws` giữ nguyên prefix tới backend:8080. `/` tới frontend:8080. Caddy trong image frontend phục vụ file dist và SPA fallback, không chuyển tiếp API. TLS kết thúc ở Traefik, Service dùng HTTP nội bộ. Không đưa /actuator ra Internet.

Frontend đã build bằng VITE_API_URL=/api/v1 và VITE_WS_URL=/ws. Vì vậy trình duyệt dùng domain hiện tại, không gọi localhost hoặc tên Service trong cluster. Biến VITE là build-time, sửa ConfigMap không đổi bundle frontend đã build.

Backend chạy prod với APP_BASE_URL, APP_FRONTEND_BASE_URL và CORS cùng domain HTTPS. Redis nội bộ dùng REDIS_SSL_ENABLED=false. Trust proxy headers bật để backend hiểu HTTPS sau Traefik. Tránh tạo thêm NodePort cho backend vì traffic cần đi qua reverse proxy tin cậy.

## 6. Kiểm tra và xử lý lỗi

```bash
kubectl -n order-qr get pods,pvc,svc,endpointslice
kubectl -n order-qr logs deploy/backend --tail=100
kubectl -n order-qr logs deploy/frontend --tail=50
kubectl -n order-qr get events --sort-by=.lastTimestamp
kubectl -n order-qr get deploy backend frontend -o custom-columns='NAME:.metadata.name,IMAGE:.spec.template.spec.containers[*].image'
kubectl -n order-qr get pods -o custom-columns='NAME:.metadata.name,IMAGE:.spec.containers[*].image,IMAGE_ID:.status.containerStatuses[*].imageID'
```

ImagePullBackOff cần đối chiếu registry hostname, tag, robot pull và namespace Secret. CrashLoopBackOff cần xem backend log, đặc biệt DB/Flyway và cấu hình còn thiếu. HTTP 503 cần xem Ready và EndpointSlice. HTTP 404 API do Caddy thường là đường Ingress chưa trỏ backend. Kiểm tra login, refresh sau tải lại trang, route SPA, WebSocket, QR URL và thao tác lưu dữ liệu trên browser thực tế. Gửi thư, upload Cloudinary và PayOS chỉ kiểm chứng được với cấu hình dịch vụ thật.

## 7. Cập nhật lần sau

Jenkins push image mới **không tự đổi Deployment**. Giai đoạn này dùng lại release.sh với hai phiên bản muốn chạy. Giữ image cũ nếu chỉ cập nhật một service.

```bash
bash release.sh "$FRONTEND_TAG" "$BACKEND_TAG"
```

Muốn GitOps hoàn toàn, đưa manifest đã gắn image vào repo Argo CD quản lý và cấu hình Image Updater cho đúng hai repository. Không đồng thời dùng script và Argo CD để ghi cùng tài nguyên. Bộ này chưa cấu hình Argo CD/Image Updater.

Sau khi đổi ConfigMap hoặc Secret ứng dụng, chạy rollout restart deploy/backend rồi kiểm tra lại. Chỉ restart không thay đổi mật khẩu đã lưu trong PostgreSQL.

local-path lưu dữ liệu trên một node, không nhân bản DB giữa các node. PVC và StatefulSet không thay thế backup. Cần sao lưu pg_dump trước nâng cấp hoặc thay migration. Bộ này phục vụ triển khai một cụm lab có domain HTTPS, chưa có DB HA hay kiểm thử tải production.
