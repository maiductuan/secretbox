# secretbox

Tool local cho macOS: secret được lưu (mã hóa) trong Keychain, tự động nhặt từ các file `.env`. Chỉ cần Python 3, không cài thêm thư viện.

## App macOS

```bash
sh build.sh
```

Lệnh trên tạo `SecretBox.app`. Kéo app vào `Applications` rồi mở, app hiện cửa sổ chính (xem theo thư mục, tạo thư mục, tìm, thêm, sửa, hiện, copy, xóa) và biểu tượng chìa khóa trên thanh menu. Đóng cửa sổ thì app vẫn chạy trên thanh menu:

- **Chọn thư mục để tự động lưu**: quét các file `.env` mỗi 10 giây.
- Bấm vào tên secret để copy (clipboard tự xóa sau 30 giây). Giữ ⌥ để xóa.
- **Thêm secret**, **Mở khi đăng nhập** (mặc định tắt).

App cần macOS 13 trở lên và Python 3 (`/usr/bin/python3` có sẵn khi đã cài Command Line Tools). App chỉ được ký tại chỗ, chép sang máy khác thì macOS sẽ chặn; hãy build lại trên máy đó.

## Dùng bằng dòng lệnh

```bash
python3 secretbox.py watch ~/code
```

Lệnh này lưu mọi biến trong `.env`, `.env.local`, ... và lưu lại mỗi khi file thay đổi. Để chạy được lâu dài thì giữ cửa sổ terminal mở. Thêm `--once` nếu chỉ muốn quét một lần.

| Việc | Lệnh |
|---|---|
| Lưu tay (không hiện khi gõ) | `python3 secretbox.py set myapp/API_KEY` |
| Lấy ra / copy | `python3 secretbox.py get myapp/API_KEY -c` |
| Xem danh sách tên | `python3 secretbox.py list` |
| Xóa | `python3 secretbox.py rm myapp/API_KEY` |
| Nhập một file | `python3 secretbox.py import path/.env -p myapp` |
| Chạy app với secret làm biến môi trường | `python3 secretbox.py run myapp -- npm start` |

Tên secret có dạng `project/KEY`. Với `watch`, project là đường dẫn thư mục tính từ thư mục được theo dõi, ví dụ `code/shop/api`.

## Cần biết

- `watch` lưu **tất cả** biến trong `.env`, kể cả biến không nhạy cảm như `PORT`.
- Xóa một dòng trong `.env` không xóa secret đã lưu. Dùng `rm` để xóa.
- File `.env` gốc vẫn còn dạng chữ thường trên đĩa; tool chỉ tạo bản lưu trong Keychain.
- Chương trình khác chạy dưới tài khoản của bạn cũng đọc được các secret này qua lệnh `security`.
- `~/.secretbox/index.json` chứa tên secret, không chứa giá trị.
- Giới hạn 2500 byte mỗi giá trị; chưa hỗ trợ giá trị nhiều dòng trong `.env`.

## License

[MIT](LICENSE)
