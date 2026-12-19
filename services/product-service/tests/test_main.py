import os

os.environ.setdefault("DATABASE_URL", "sqlite:///./test.db")

from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app.database import Base, get_db
from app.main import app, SAMPLE_PRODUCTS, seed_products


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
    db = TestingSessionLocal()
    try:
        seed_products(db)
    finally:
        db.close()


def test_seed_and_list_products():
    response = client.get("/products")

    assert response.status_code == 200
    assert len(response.json()) == 10


def test_get_product():
    response = client.get("/products/1")

    assert response.status_code == 200
    assert response.json()["name"] == SAMPLE_PRODUCTS[0]["name"]


def test_create_product():
    response = client.post(
        "/products",
        json={
            "name": "USB Cable",
            "description": "USB-C charging cable",
            "price": 12.50,
            "stock": 100,
        },
    )

    assert response.status_code == 201
    assert response.json()["name"] == "USB Cable"


def test_reduce_stock():
    before = client.get("/products/1").json()
    response = client.patch("/products/1/stock", json={"quantity": 3})

    assert response.status_code == 200
    assert response.json()["stock"] == before["stock"] - 3


def test_insufficient_stock():
    response = client.patch("/products/1/stock", json={"quantity": 1000})

    assert response.status_code == 400
    assert response.json() == {"detail": "Insufficient stock"}


def test_health():
    response = client.get("/health")

    assert response.status_code == 200
    assert response.json() == {"status": "ok"}
