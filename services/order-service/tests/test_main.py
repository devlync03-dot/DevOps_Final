import os

os.environ.setdefault("DATABASE_URL", "sqlite:///./test.db")
os.environ.setdefault("JWT_SECRET", "test-only-secret-that-is-at-least-32-bytes")
os.environ.setdefault("PRODUCT_SERVICE_URL", "http://product-service:8000")

from unittest.mock import patch

import httpx
import jwt
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app.database import Base, get_db
from app.main import app


engine = create_engine(
    "sqlite://",
    connect_args={"check_same_thread": False},
    poolclass=StaticPool,
)
TestingSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)


def override_get_db():
    db = TestingSessionLocal()
    try:
        yield db
    finally:
        db.close()


app.dependency_overrides[get_db] = override_get_db
client = TestClient(app)


def setup_function():
    Base.metadata.drop_all(bind=engine)
    Base.metadata.create_all(bind=engine)


def auth_header(user_id: int = 42) -> dict:
    token = jwt.encode(
        {"sub": str(user_id)},
        os.environ["JWT_SECRET"],
        algorithm="HS256",
    )
    return {"Authorization": f"Bearer {token}"}


class FakeProductClient:
    def __init__(self, *args, **kwargs):
        pass

    def __enter__(self):
        return self

    def __exit__(self, *args):
        return False

    def get(self, url):
        return httpx.Response(
            200,
            json={"id": 1, "name": "Laptop", "description": "Laptop", "price": 100.0, "stock": 10},
        )

    def patch(self, url, json):
        return httpx.Response(200, json={"id": 1, "stock": 10 - json["quantity"]})


def test_create_order():
    with patch("app.main.httpx.Client", FakeProductClient):
        response = client.post(
            "/orders",
            headers=auth_header(),
            json={"items": [{"product_id": 1, "quantity": 2}]},
        )

    assert response.status_code == 201
    assert response.json()["user_id"] == 42
    assert response.json()["total"] == 200.0
    assert response.json()["items"][0]["product_id"] == 1


def test_list_current_users_orders_only():
    with patch("app.main.httpx.Client", FakeProductClient):
        client.post(
            "/orders",
            headers=auth_header(42),
            json={"items": [{"product_id": 1, "quantity": 1}]},
        )
        client.post(
            "/orders",
            headers=auth_header(99),
            json={"items": [{"product_id": 1, "quantity": 1}]},
        )

    response = client.get("/orders", headers=auth_header(42))

    assert response.status_code == 200
    assert len(response.json()) == 1
    assert response.json()[0]["user_id"] == 42


def test_reject_insufficient_stock():
    class LowStockClient(FakeProductClient):
        def get(self, url):
            return httpx.Response(
                200,
                json={"id": 1, "name": "Laptop", "description": "Laptop", "price": 100.0, "stock": 1},
            )

    with patch("app.main.httpx.Client", LowStockClient):
        response = client.post(
            "/orders",
            headers=auth_header(),
            json={"items": [{"product_id": 1, "quantity": 2}]},
        )

    assert response.status_code == 400
    assert response.json() == {"detail": "Insufficient stock"}


def test_product_service_down_returns_503():
    class DownClient(FakeProductClient):
        def get(self, url):
            request = httpx.Request("GET", url)
            raise httpx.ConnectError("product service down", request=request)

    with patch("app.main.httpx.Client", DownClient):
        response = client.post(
            "/orders",
            headers=auth_header(),
            json={"items": [{"product_id": 1, "quantity": 1}]},
        )

    assert response.status_code == 503
    assert response.json() == {"detail": "Product service unavailable"}


def test_health():
    response = client.get("/health")

    assert response.status_code == 200
    assert response.json() == {"status": "ok"}
